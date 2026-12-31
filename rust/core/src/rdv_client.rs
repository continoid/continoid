//! The rendezvous client: one WebSocket per device to the control service (spec 4.7, 6.2).
//!
//! Signs in with the node key (signed by the app's keystore through `Signer`). The fast way is one flight:
//! the signature is made while DNS, TCP and TLS run, and the hello, the sign-in, the registration and the
//! warm relay request ride in the upgrade request (docs/connect-anywhere-latency.md). A service that does not
//! take it (older, or the clock is off) gets the challenge flow. The socket stays warm with an adaptive
//! keep-alive (60 s, doubling after 3 clean intervals up to 270 s, halving after a drop) and reconnects with
//! full jitter (2 s base, 5 minute cap) after one quick retry, or at once when asked to refresh.

use continoid_connect_proto::rdv::{self, FastHello, Msg, RelayInfo, WarmRequest};
use continoid_connect_proto::{b64, derive};
use futures_util::{FutureExt, SinkExt, StreamExt};
use std::collections::VecDeque;
use std::future::Future;
use std::net::IpAddr;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tokio::sync::{mpsc, Notify};
use tokio_tungstenite::tungstenite::http::Uri;
use tokio_tungstenite::tungstenite::protocol::WebSocketConfig;
use tokio_tungstenite::tungstenite::Message as WsMessage;

pub type Signer = Arc<dyn Fn(Vec<u8>) -> Pin<Box<dyn Future<Output = Option<Vec<u8>>> + Send>> + Send + Sync>;

#[derive(Debug)]
pub enum RdvEvent {
    /// A step of the connection finished (dns, tcp, tls, upgrade, challenge, signed), for the waterfall.
    Timing(&'static str),
    /// Signed in. `generation`: monotonic id of this connection. `inline_ids`: the registration that went with the
    /// sign-in (the service answers `registered` next). `registered`: whether `inline_ids` matched the current ID
    /// set at welcome time (when false, the node must send a `register` message before persistent frames flush).
    /// `warm_inline`: the exact warm relay request that went too. `relays`: the pool, when the service lists it.
    Connected { generation: u64, inline_ids: Option<Vec<String>>, registered: bool, warm_inline: Option<WarmRequest>, relays: Vec<RelayInfo> },
    Disconnected(String),
    Msg(Msg),
}

/// What the next sign-in carries, kept current by the node.
#[derive(Default)]
pub struct Shared {
    pub ids: Mutex<Vec<String>>,
    pub warm: Mutex<Option<WarmRequest>>,
    last_heard: Mutex<Option<Instant>>,
}

/// An outbound frame tagged with an optional connection generation.
/// `Some(gen)` frames are dropped once a newer connection generation (`> gen`) starts;
/// `None` frames are not replayed by the node and are carried across reconnects.
#[derive(Debug)]
struct Outbound {
    generation: Option<u64>,
    msg: Msg,
}

const MAX_CARRY: usize = 256;

fn push_carry(carry: &mut VecDeque<Msg>, msg: Msg) {
    if carry.len() >= MAX_CARRY {
        carry.pop_front();
    }
    carry.push_back(msg);
}

fn drain_for_generation(out_rx: &mut mpsc::UnboundedReceiver<Outbound>, conn_gen: u64, carry: &mut VecDeque<Msg>) {
    while let Ok(outbound) = out_rx.try_recv() {
        if outbound.generation.is_none_or(|g| g >= conn_gen) {
            push_carry(carry, outbound.msg);
        }
    }
}

async fn flush_carry(ws: &mut tokio_tungstenite::WebSocketStream<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>>, carry: &mut VecDeque<Msg>) -> bool {
    while let Some(msg) = carry.pop_front() {
        if ws.send(WsMessage::Text(msg.to_text().into())).await.is_err() {
            carry.push_front(msg);
            return false;
        }
    }
    true
}

pub struct RdvClient {
    out: mpsc::UnboundedSender<Outbound>,
    stop: tokio::sync::watch::Sender<bool>,
    kick: Arc<Notify>,
    pub shared: Arc<Shared>,
}

impl RdvClient {
    /// Queues a frame that must survive reconnects (not replayed by the node).
    pub fn send(&self, msg: Msg) {
        let _ = self.out.send(Outbound { generation: None, msg });
    }

    /// Queues a frame scoped to `generation`; dropped if a newer connection generation replaces it before send.
    pub fn send_for(&self, generation: u64, msg: Msg) {
        let _ = self.out.send(Outbound { generation: Some(generation), msg });
    }

    pub fn stop(&self) {
        let _ = self.stop.send(true);
    }

    /// Reconnect now, without the back-off: after a network change, or when the socket has been quiet too long
    /// to trust (a phone that was asleep may hold a socket its network dropped long ago).
    pub fn refresh(&self) {
        self.kick.notify_one();
    }

    /// How long since the service last sent anything (a frame or a pong); `None` before the first connection.
    pub fn quiet_for(&self) -> Option<Duration> {
        self.shared.last_heard.lock().unwrap().map(|t| t.elapsed())
    }
}

impl Drop for RdvClient {
    fn drop(&mut self) {
        let _ = self.stop.send(true);
    }
}

/// `wss://` always; `ws://` only to loopback, private, carrier-NAT or tailnet addresses (local tests).
pub fn allowed_url(url: &str) -> bool {
    url.parse::<Uri>().is_ok_and(|uri| allowed_uri(&uri))
}

fn allowed_uri(uri: &Uri) -> bool {
    let (Some(authority), Some(host)) = (uri.authority(), uri.host()) else { return false };
    // Use the same URI parser as the WebSocket request. A private address in user info is not the destination.
    if authority.as_str().contains('@') || host.is_empty() {
        return false;
    }
    if authority.as_str() != host && uri.port_u16().is_none() {
        return false;
    }
    match uri.scheme_str() {
        Some("wss") => return true,
        Some("ws") => (),
        _ => return false,
    }
    let host = host.trim_matches(|c| c == '[' || c == ']');
    match host.parse::<IpAddr>() {
        Ok(ip) => allowed_cleartext_ip(ip),
        Err(_) => host == "localhost",
    }
}

fn normalized_authority(uri: &Uri) -> String {
    let Some(host) = uri.host() else { return String::new() };
    let host = host.to_ascii_lowercase();
    let default_port = match uri.scheme_str() {
        Some("wss") => Some(443),
        Some("ws") => Some(80),
        _ => None,
    };
    match uri.port_u16() {
        Some(port) if Some(port) != default_port => format!("{host}:{port}"),
        _ => host,
    }
}

fn allowed_cleartext_ip(ip: IpAddr) -> bool {
    crate::addrs::route_of(ip) != crate::addrs::Route::Direct || ip.is_loopback()
}

fn full_jitter(attempt: u32) -> Duration {
    let cap = 300_000u64;
    let base = 2_000u64.saturating_mul(1u64 << attempt.min(10)).min(cap);
    let mut bytes = [0u8; 8];
    ring::rand::SecureRandom::fill(&ring::rand::SystemRandom::new(), &mut bytes).expect("random");
    Duration::from_millis(u64::from_be_bytes(bytes) % base.max(1))
}

fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

pub fn start(url: String, node_public_key: Vec<u8>, app: String, signer: Signer, shared: Arc<Shared>, events: mpsc::UnboundedSender<RdvEvent>) -> RdvClient {
    let (out, mut out_rx) = mpsc::unbounded_channel::<Outbound>();
    let (stop, mut stop_rx) = tokio::sync::watch::channel(false);
    let kick = Arc::new(Notify::new());
    let client = RdvClient { out, stop, kick: kick.clone(), shared: shared.clone() };
    tokio::spawn(async move {
        let mut attempt = 0u32;
        let mut keepalive = 60u64;
        let mut generation = 0u64;
        let mut carry = VecDeque::new();
        loop {
            if *stop_rx.borrow() {
                break;
            }
            let outcome = session(&url, &node_public_key, &app, &signer, &shared, &events, &mut out_rx, &mut stop_rx, &kick, &mut keepalive, &mut generation, &mut carry).await;
            if *stop_rx.borrow() {
                break;
            }
            let _ = events.send(RdvEvent::Disconnected(outcome.clone()));
            let refresh = outcome == "refresh";
            if outcome == "clean" || refresh {
                attempt = 0;
            } else {
                attempt = attempt.saturating_add(1);
                keepalive = (keepalive / 2).max(60);
            }
            // A refresh reconnects at once. The first failure retries almost at once (a process Android has just
            // started can be refused the network for its first moments); later ones back off with full jitter,
            // unless a refresh (network change, foreground) cuts the wait short.
            let wait = if refresh {
                Duration::ZERO
            } else if attempt == 1 && outcome != "clean" {
                Duration::from_millis(500)
            } else {
                full_jitter(attempt)
            };
            tokio::select! {
                _ = tokio::time::sleep(wait) => {}
                _ = kick.notified() => { attempt = 0; }
                _ = stop_rx.changed() => break,
            }
        }
    });
    client
}

#[allow(clippy::too_many_arguments)]
async fn session(
    url: &str,
    node: &[u8],
    app: &str,
    signer: &Signer,
    shared: &Shared,
    events: &mpsc::UnboundedSender<RdvEvent>,
    out_rx: &mut mpsc::UnboundedReceiver<Outbound>,
    stop_rx: &mut tokio::sync::watch::Receiver<bool>,
    kick: &Notify,
    keepalive: &mut u64,
    generation: &mut u64,
    carry: &mut VecDeque<Msg>,
) -> String {
    use tokio_tungstenite::tungstenite::client::IntoClientRequest;
    let Ok(mut request) = url.into_client_request() else { return "insecure_url".into() };
    if !allowed_uri(request.uri()) {
        return "insecure_url".into();
    }
    let authority = normalized_authority(request.uri());
    // The single flight: sign while DNS, TCP and TLS run (the keystore can take tens of milliseconds).
    let ts = now_ms();
    let mut cnonce = [0u8; 16];
    ring::rand::SecureRandom::fill(&ring::rand::SystemRandom::new(), &mut cnonce).expect("random");
    let signing = signer(derive::auth_message_v2(&authority, ts, &cnonce, node));
    // A refresh (foreground, network change) abandons an attempt still under way: it may be stuck on a network
    // that is gone, waiting out TCP retransmits, while a fresh one would be up in a few round trips.
    // If transport() fails immediately, return without waiting out the signer timeout.
    let (stream, signature) = {
        let mut transport_fut = std::pin::pin!(tokio::time::timeout(Duration::from_secs(10), transport(&request, events)));
        let mut sign_fut = std::pin::pin!(tokio::time::timeout(
            Duration::from_secs(10),
            signing.map(|sig| {
                let _ = events.send(RdvEvent::Timing("signed"));
                sig
            }),
        ));
        let mut signed = None;
        let stream = loop {
            tokio::select! {
                _ = kick.notified() => return "refresh".into(),
                res = &mut transport_fut => match res {
                    Ok(Some(stream)) => break stream,
                    _ => return "connect_failed".into(),
                },
                res = &mut sign_fut, if signed.is_none() => {
                    signed = Some(res.ok().flatten());
                }
            }
        };
        let signature = match signed {
            Some(sig) => sig,
            None => tokio::select! {
                _ = kick.notified() => return "refresh".into(),
                res = &mut sign_fut => res.ok().flatten(),
            },
        };
        (stream, signature)
    };
    let ids = shared.ids.lock().unwrap().clone();
    let warm = shared.warm.lock().unwrap().clone();
    let mut fast_sent = None;
    if let Some(sig) = signature {
        let hello = FastHello {
            v: rdv::PROTOCOL_VERSION,
            node: b64::url_encode(node),
            app: app.to_string(),
            keepalive: *keepalive as u32,
            ts,
            cnonce: b64::url_encode(&cnonce),
            sig: b64::url_encode(&sig),
            ids: (!ids.is_empty()).then(|| ids.clone()),
            warm: warm.clone(),
        };
        let value = b64::url_encode(serde_json::to_string(&hello).expect("hello").as_bytes());
        if let Ok(header) = value.parse() {
            request.headers_mut().insert(rdv::HELLO_HEADER, header);
            fast_sent = Some(hello);
        }
    }
    let config = WebSocketConfig::default().max_message_size(Some(rdv::MAX_FRAME_BYTES)).max_frame_size(Some(rdv::MAX_FRAME_BYTES));
    let upgrade = tokio_tungstenite::client_async_with_config(request, stream, Some(config));
    let (mut ws, response) = tokio::select! {
        upgraded = tokio::time::timeout(Duration::from_secs(10), upgrade) => match upgraded {
            Ok(Ok(pair)) => pair,
            _ => return "connect_failed".into(),
        },
        _ = kick.notified() => return "refresh".into(),
    };
    let _ = events.send(RdvEvent::Timing("upgrade"));
    let next = |text: Option<Result<WsMessage, _>>| -> Option<Msg> {
        match text {
            Some(Ok(WsMessage::Text(t))) => Msg::parse(t.as_str()),
            _ => None,
        }
    };
    let fast = fast_sent.filter(|_| response.headers().contains_key(rdv::WELCOME_HEADER));
    let fast_ids = fast.as_ref().and_then(|h| h.ids.clone());
    let warm_inline = fast.as_ref().and_then(|h| h.warm.clone());
    if fast.is_none() {
        // The challenge flow: an older service, or one that did not take the single flight.
        let hello = Msg::Hello { v: rdv::PROTOCOL_VERSION, node: b64::url_encode(node), app: app.to_string(), keepalive: *keepalive as u32 };
        if ws.send(WsMessage::Text(hello.to_text().into())).await.is_err() {
            return "send_failed".into();
        }
        let Ok(challenge) = tokio::time::timeout(Duration::from_secs(10), ws.next()).await else { return "timeout".into() };
        let Some(Msg::Challenge { nonce, pow }) = next(challenge) else { return "no_challenge".into() };
        let _ = events.send(RdvEvent::Timing("challenge"));
        let Some(nonce) = b64::url_decode(&nonce).filter(|n| n.len() == 32) else { return "bad_challenge".into() };
        let message = derive::auth_message(&nonce, node);
        let Some(signature) = signer(message).await else { return "sign_failed".into() };
        let _ = events.send(RdvEvent::Timing("signed"));
        let solution = if pow > 0 && pow <= 24 {
            let nonce_owned = nonce.clone();
            let node_owned = node.to_vec();
            let Ok(solved) = tokio::task::spawn_blocking(move || derive::pow_solve(&nonce_owned, &node_owned, pow)).await else {
                return "pow_failed".into();
            };
            Some(b64::url_encode(&solved))
        } else {
            None
        };
        let auth = Msg::Auth { sig: b64::url_encode(&signature), pow: solution };
        if ws.send(WsMessage::Text(auth.to_text().into())).await.is_err() {
            return "send_failed".into();
        }
    }
    let welcome = tokio::select! {
        welcome = tokio::time::timeout(Duration::from_secs(10), ws.next()) => welcome,
        _ = kick.notified() => return "refresh".into(),
    };
    let Ok(welcome) = welcome else { return "timeout".into() };
    let relays = match next(welcome) {
        Some(Msg::Welcome { relays, .. }) => relays.unwrap_or_default(),
        Some(Msg::Error { code, .. }) => return format!("refused_{code}"),
        _ => return "no_welcome".into(),
    };
    *generation = generation.saturating_add(1);
    let conn_gen = *generation;
    // Drop stale generation-scoped frames from older connections; carry non-replayed frames forward.
    drain_for_generation(out_rx, conn_gen, carry);
    let current_ids = shared.ids.lock().unwrap().clone();
    let mut registered = fast_ids.as_ref() == Some(&current_ids);
    *shared.last_heard.lock().unwrap() = Some(Instant::now());
    let _ = events.send(RdvEvent::Connected { generation: conn_gen, inline_ids: fast_ids, registered, warm_inline, relays });
    if registered && !flush_carry(&mut ws, carry).await {
        return "send_failed".into();
    }

    let interval_s = *keepalive;
    let mut clean_intervals = 0u32;
    let mut ping = tokio::time::interval(Duration::from_secs(interval_s));
    ping.tick().await;
    let mut last_heard = tokio::time::Instant::now();
    loop {
        tokio::select! {
            _ = stop_rx.changed() => {
                let _ = ws.close(None).await;
                return "stopped".into();
            }
            _ = kick.notified() => {
                let _ = ws.close(None).now_or_never();
                return "refresh".into();
            }
            msg = out_rx.recv() => {
                let Some(outbound) = msg else { return "stopped".into() };
                if outbound.generation.is_some_and(|g| g < conn_gen) {
                    continue;
                }
                let is_register = matches!(outbound.msg, Msg::Register { .. });
                let persist = outbound.generation.is_none();
                if persist && !registered {
                    push_carry(carry, outbound.msg);
                    continue;
                }
                let msg = outbound.msg;
                if ws.send(WsMessage::Text(msg.to_text().into())).await.is_err() {
                    if persist {
                        push_carry(carry, msg);
                    }
                    return "send_failed".into();
                }
                if is_register && !registered {
                    registered = true;
                    if !flush_carry(&mut ws, carry).await {
                        return "send_failed".into();
                    }
                }
            }
            _ = ping.tick() => {
                if last_heard.elapsed() > Duration::from_secs(interval_s * 2 + 10) {
                    return "keepalive_timeout".into();
                }
                if ws.send(WsMessage::Ping(Vec::new().into())).await.is_err() {
                    return "send_failed".into();
                }
                clean_intervals += 1;
                if clean_intervals >= 3 && *keepalive < 270 {
                    // The network kept the socket for three intervals: try a longer one next session.
                    *keepalive = (*keepalive * 2).min(270);
                    clean_intervals = 0;
                }
            }
            incoming = ws.next() => {
                // Only a frame counts as hearing from the service; a close or an error does not.
                if matches!(incoming, Some(Ok(_))) {
                    last_heard = tokio::time::Instant::now();
                    *shared.last_heard.lock().unwrap() = Some(Instant::now());
                }
                match incoming {
                    Some(Ok(WsMessage::Text(text))) => {
                        if let Some(msg) = Msg::parse(text.as_str()) {
                            let _ = events.send(RdvEvent::Msg(msg));
                        }
                    }
                    Some(Ok(WsMessage::Close(_))) | None | Some(Err(_)) => return "closed".into(),
                    _ => {}
                }
            }
        }
    }
}

/// DNS, TCP and TLS as separate steps, each reported for the waterfall; the upgrade follows with the hello.
async fn transport(request: &tokio_tungstenite::tungstenite::handshake::client::Request, events: &mpsc::UnboundedSender<RdvEvent>) -> Option<tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>> {
    let host = request.uri().host()?.trim_matches(|c| c == '[' || c == ']').to_string();
    let tls = request.uri().scheme_str() == Some("wss");
    let port = request.uri().port_u16().unwrap_or(if tls { 443 } else { 80 });
    let addrs: Vec<std::net::SocketAddr> = tokio::net::lookup_host((host.as_str(), port)).await.ok()?.collect();
    let _ = events.send(RdvEvent::Timing("dns"));
    let mut tcp = None;
    for addr in addrs {
        if !tls && !allowed_cleartext_ip(addr.ip()) {
            continue;
        }
        if let Ok(stream) = tokio::net::TcpStream::connect(addr).await {
            tcp = Some(stream);
            break;
        }
    }
    let tcp = tcp?;
    let _ = tcp.set_nodelay(true);
    let _ = events.send(RdvEvent::Timing("tcp"));
    if !tls {
        return Some(tokio_tungstenite::MaybeTlsStream::Plain(tcp));
    }
    let name = rustls::pki_types::ServerName::try_from(host).ok()?;
    let stream = tokio_rustls::TlsConnector::from(tls_config()).connect(name, tcp).await.ok()?;
    let _ = events.send(RdvEvent::Timing("tls"));
    Some(tokio_tungstenite::MaybeTlsStream::Rustls(stream))
}

/// One TLS configuration per process (the Web PKI roots), so reconnects can resume the TLS session.
fn tls_config() -> Arc<rustls::ClientConfig> {
    static CONFIG: std::sync::OnceLock<Arc<rustls::ClientConfig>> = std::sync::OnceLock::new();
    CONFIG
        .get_or_init(|| {
            let mut roots = rustls::RootCertStore::empty();
            roots.extend(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
            let tls = rustls::ClientConfig::builder_with_provider(Arc::new(rustls::crypto::ring::default_provider()))
                .with_safe_default_protocol_versions()
                .expect("TLS versions")
                .with_root_certificates(roots)
                .with_no_client_auth();
            Arc::new(tls)
        })
        .clone()
}

#[cfg(test)]
pub(crate) struct TestRdvRx(mpsc::UnboundedReceiver<Outbound>);

#[cfg(test)]
impl TestRdvRx {
    pub(crate) fn try_recv(&mut self) -> Option<Msg> {
        self.0.try_recv().ok().map(|item| item.msg)
    }
}

#[cfg(test)]
pub(crate) fn test_client(shared: Arc<Shared>) -> (RdvClient, TestRdvRx) {
    let (out, out_rx) = mpsc::unbounded_channel::<Outbound>();
    let (stop, _) = tokio::sync::watch::channel(false);
    (RdvClient { out, stop, kick: Arc::new(Notify::new()), shared }, TestRdvRx(out_rx))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn urls() {
        assert!(allowed_url("wss://connect.example.invalid/v1/ws"));
        assert!(allowed_url("ws://127.0.0.1:8080/v1/ws"));
        assert!(allowed_url("ws://100.121.85.33:18450/v1/ws"));
        assert!(allowed_url("ws://localhost:8080/v1/ws"));
        assert!(allowed_url("ws://[::1]/v1/ws"));
        assert!(allowed_url("ws://[::1]:8080/v1/ws"));
        assert!(allowed_url("ws://[fd00::1]/v1/ws"));
        assert!(!allowed_url("ws://[2001:4860:4860::8888]/v1/ws"));
        assert!(!allowed_url("ws://[::1/v1/ws"));
        assert!(!allowed_url("ws://connect.example.invalid/v1/ws"));
        assert!(!allowed_url("ws://8.8.8.8/v1/ws"));
        assert!(!allowed_url("ws://[::ffff:8.8.8.8]/v1/ws"));
        assert!(!allowed_url("ws://localhost:invalid/v1/ws"));
        assert!(!allowed_url("ws://localhost:65536/v1/ws"));
        assert!(!allowed_url("ws://127.0.0.1:80@8.8.8.8/v1/ws"));
        assert!(!allowed_url("ws://[::1]:80@8.8.8.8/v1/ws"));
        assert!(!allowed_url("ws://localhost:80@public.example.invalid/v1/ws"));
        assert!(!allowed_url("wss://name:password@public.example.invalid/v1/ws"));
        assert!(!allowed_url("wss:///v1/ws"));
        assert!(!allowed_url("http://x"));
    }

    #[test]
    fn normalizes_authority_for_signing() {
        let norm = |s: &str| normalized_authority(&s.parse::<Uri>().unwrap());
        assert_eq!(norm("wss://CONNECT.Example.INVALID:443/v1/ws"), "connect.example.invalid");
        assert_eq!(norm("wss://connect.example.invalid:8443/v1/ws"), "connect.example.invalid:8443");
        assert_eq!(norm("ws://LOCALHOST:80/v1/ws"), "localhost");
        assert_eq!(norm("ws://[::1]:80/v1/ws"), "[::1]");
        assert_eq!(norm("ws://[::1]:8080/v1/ws"), "[::1]:8080");
    }

    #[test]
    fn drain_for_generation_keeps_persistent_and_current_drops_stale() {
        let (tx, mut rx) = mpsc::unbounded_channel::<Outbound>();
        let old_reg = Msg::Register { ids: vec!["old".into()] };
        let keep_claim = Msg::RelayClaim { rdv: "r".into(), sid: "s1".into(), side: 1 };
        let keep_cand = Msg::Signal { rdv: "r".into(), side: 0, sid: "s2".into(), body: "cand".into() };
        let old_warm = Msg::RelayWarm { request: WarmRequest::default() };
        let cur_reg = Msg::Register { ids: vec!["new".into()] };
        tx.send(Outbound { generation: Some(1), msg: old_reg }).unwrap();
        tx.send(Outbound { generation: None, msg: keep_claim.clone() }).unwrap();
        tx.send(Outbound { generation: Some(1), msg: old_warm }).unwrap();
        tx.send(Outbound { generation: None, msg: keep_cand.clone() }).unwrap();
        tx.send(Outbound { generation: Some(2), msg: cur_reg.clone() }).unwrap();

        let mut carry = VecDeque::new();
        drain_for_generation(&mut rx, 2, &mut carry);
        assert_eq!(carry.into_iter().collect::<Vec<_>>(), vec![keep_claim, keep_cand, cur_reg]);
    }

    #[test]
    fn carry_queue_is_bounded_dropping_oldest() {
        let mut carry = VecDeque::new();
        for i in 0..(MAX_CARRY + 3) {
            push_carry(&mut carry, Msg::RelayRelease { sid: format!("s{i}") });
        }
        assert_eq!(carry.len(), MAX_CARRY);
        assert_eq!(carry.front(), Some(&Msg::RelayRelease { sid: "s3".into() }));
        assert_eq!(carry.back(), Some(&Msg::RelayRelease { sid: format!("s{}", MAX_CARRY + 2) }));
    }
}
