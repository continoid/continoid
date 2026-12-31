//! TURN over UDP (RFC 8656), using TURN REST credentials from a relay grant.

use crate::addrs::canonical;
use crate::mux::{next_turn_id, Mux, Path};
use crate::stun::{self, Message};
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::watch;

pub struct Allocation {
    pub id: u64,
    mux: Arc<Mux>,
    pub server: SocketAddr,
    pub relay_id: String,
    username: String,
    password: String,
    auth: Mutex<Auth>,
    pub relayed: SocketAddr,
    pub mapped: SocketAddr,
    pub lifetime: Duration,
    /// A refresh failed (credentials revoked or expired, or the relay gone): the relay lets it lapse, so nothing new
    /// may use it.
    dead: AtomicBool,
    stop: watch::Sender<bool>,
}

#[derive(Clone, Default)]
struct Auth {
    realm: String,
    nonce: String,
    key: Vec<u8>,
}

/// The relay already holds an allocation for this socket (RFC 8656 437): a process that was killed left it.
pub const MISMATCH: &str = "allocation mismatch (437)";
/// Nothing came back from the relay (UDP blocked, or the relay is down).
pub const NO_ANSWER: &str = "relay did not answer";
/// The relay refused the request: the credentials (401 twice, revoked or expired), or anything else it forbids.
pub const REFUSED: &str = "relay refused";

/// A relay's realm and nonce from an earlier exchange: the next request can carry credentials at once
/// instead of being refused first (one round trip less). A stale nonce costs that round trip back (438).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Realm {
    pub realm: String,
    pub nonce: String,
}

fn parse_port(p: &str) -> Option<u16> {
    if p.is_empty() || !p.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let port: u16 = p.parse().ok()?;
    (port > 0).then_some(port)
}

/// `turn:host:port?transport=udp` to (host, port); other schemes and transports are skipped in phase 1.
pub fn parse_udp_url(url: &str) -> Option<(String, u16)> {
    let rest = url.strip_prefix("turn:")?;
    let (hostport, query) = rest.split_once('?').unwrap_or((rest, ""));
    if !query.is_empty() && query != "transport=udp" {
        return None;
    }
    let (host, port) = if let Some(after_open) = hostport.strip_prefix('[') {
        let (addr, tail) = after_open.split_once(']')?;
        if addr.is_empty() || addr.parse::<std::net::Ipv6Addr>().is_err() {
            return None;
        }
        let port = if tail.is_empty() {
            3478
        } else {
            parse_port(tail.strip_prefix(':')?)?
        };
        (addr, port)
    } else if hostport.parse::<std::net::Ipv6Addr>().is_ok() {
        // Bare IPv6 literal without brackets: treat the whole string as the host with default port.
        (hostport, 3478)
    } else {
        match hostport.rsplit_once(':') {
            Some((h, p)) if !h.is_empty() && !h.contains(':') => (h, parse_port(p)?),
            Some(_) => return None,
            None => (hostport, 3478),
        }
    };
    if host.is_empty() {
        return None;
    }
    Some((host.to_string(), port))
}

/// Asks the relay for its realm and nonce (an unauthenticated request it refuses with 401).
async fn challenge(mux: &Mux, server: SocketAddr) -> Result<Realm, String> {
    let mut first = Message::request(stun::ALLOCATE);
    first.add(stun::ATTR_REQUESTED_TRANSPORT, vec![17, 0, 0, 0]);
    let (reply, _) = mux.transact(Path::direct(server), &first.encode(None, true), first.txid, 5, true).await.ok_or(NO_ANSWER)?;
    match reply.error_code() {
        Some(401) => Ok(Realm { realm: reply.string(stun::ATTR_REALM).ok_or("no realm")?, nonce: reply.string(stun::ATTR_NONCE).ok_or("no nonce")? }),
        Some(437) => Err(MISMATCH.into()),
        code => Err(format!("unexpected allocate reply {code:?}")),
    }
}

/// Ends an allocation this process does not hold (one a killed process left on the relay for this socket),
/// with that allocation's own credentials. `Ok(true)`: ended; `Ok(false)`: the relay had none for this socket.
pub async fn release_left_behind(mux: Arc<Mux>, server: SocketAddr, username: &str, password: &str, realm: Option<Realm>) -> Result<bool, String> {
    let server = canonical(server);
    let realm = match realm {
        Some(r) => r,
        None => challenge_any(&mux, server).await?,
    };
    let key = stun::long_term_key(username, &realm.realm, password);
    let (stop, _) = watch::channel(false);
    let probe = Allocation {
        id: 0,
        mux: mux.clone(),
        server,
        relay_id: String::new(),
        username: username.to_string(),
        password: password.to_string(),
        auth: Mutex::new(Auth { realm: realm.realm, nonce: realm.nonce, key }),
        relayed: server,
        mapped: server,
        lifetime: Duration::ZERO,
        dead: AtomicBool::new(false),
        stop,
    };
    match probe.refresh(0).await {
        Ok(()) => Ok(true),
        Err(e) if e == MISMATCH => Ok(false),
        Err(e) => Err(e),
    }
}

/// The realm and nonce with a Refresh (refused with 401 either way, and it works while an allocation exists).
async fn challenge_any(mux: &Mux, server: SocketAddr) -> Result<Realm, String> {
    let mut first = Message::request(stun::REFRESH);
    first.add(stun::ATTR_LIFETIME, 0u32.to_be_bytes().to_vec());
    let (reply, _) = mux.transact(Path::direct(server), &first.encode(None, true), first.txid, 5, true).await.ok_or(NO_ANSWER)?;
    match reply.error_code() {
        Some(401) | Some(438) => Ok(Realm { realm: reply.string(stun::ATTR_REALM).ok_or("no realm")?, nonce: reply.string(stun::ATTR_NONCE).ok_or("no nonce")? }),
        Some(437) => Err(MISMATCH.into()),
        code => Err(format!("unexpected refresh reply {code:?}")),
    }
}

impl Allocation {
    pub async fn allocate(mux: Arc<Mux>, server: SocketAddr, relay_id: &str, username: &str, password: &str) -> Result<Arc<Allocation>, String> {
        Self::allocate_with(mux, server, relay_id, username, password, None).await
    }

    /// Allocates with the relay's realm and nonce from an earlier exchange when there is one (one round trip).
    pub async fn allocate_with(mux: Arc<Mux>, server: SocketAddr, relay_id: &str, username: &str, password: &str, cached: Option<Realm>) -> Result<Arc<Allocation>, String> {
        let server = canonical(server);
        let Realm { realm, nonce } = match cached {
            Some(r) => r,
            None => challenge(&mux, server).await?,
        };
        let key = stun::long_term_key(username, &realm, password);
        let (stop, mut stop_rx) = watch::channel(false);
        let id = next_turn_id();
        let partial = Allocation {
            id,
            mux: mux.clone(),
            server,
            relay_id: relay_id.to_string(),
            username: username.to_string(),
            password: password.to_string(),
            auth: Mutex::new(Auth { realm, nonce, key }),
            relayed: server,
            mapped: server,
            lifetime: Duration::from_secs(600),
            dead: AtomicBool::new(false),
            stop,
        };
        let reply = partial
            .authed(|| {
                let mut m = Message::request(stun::ALLOCATE);
                m.add(stun::ATTR_REQUESTED_TRANSPORT, vec![17, 0, 0, 0]);
                m.add(stun::ATTR_LIFETIME, 600u32.to_be_bytes().to_vec());
                m
            })
            .await?;
        let relayed = reply.xor_address(stun::ATTR_XOR_RELAYED_ADDRESS).ok_or("no relayed address")?;
        let mapped = reply.xor_address(stun::ATTR_XOR_MAPPED_ADDRESS).unwrap_or(server);
        let lifetime = Duration::from_secs(u64::from(reply.u32(stun::ATTR_LIFETIME).unwrap_or(600)));
        if lifetime.is_zero() {
            return Err("zero lifetime".into());
        }
        mux.add_turn_owned(server, id);
        let mut seed = [0u8; 2];
        ring::rand::SecureRandom::fill(&ring::rand::SystemRandom::new(), &mut seed).expect("random");
        mux.seed_channels(server, u16::from_be_bytes(seed));
        let mut refresh_interval = Duration::from_secs((lifetime.as_secs() / 2).clamp(1, 240));
        let allocation = Arc::new(Allocation { relayed: canonical(relayed), mapped: canonical(mapped), lifetime, ..partial });
        let keeper = Arc::downgrade(&allocation);
        tokio::spawn(async move {
            // Refresh before the server-granted lifetime lapses, and at least every 4 minutes so
            // channels (10 minutes) and permissions (5) stay bound.
            loop {
                if *stop_rx.borrow() {
                    break;
                }
                tokio::select! {
                    _ = tokio::time::sleep(refresh_interval) => {}
                    changed = stop_rx.changed() => {
                        if changed.is_err() || *stop_rx.borrow() {
                            break;
                        }
                    }
                }
                let Some(allocation) = keeper.upgrade() else { break };
                if allocation.is_dead() {
                    break;
                }
                match allocation.refresh_lifetime(600).await {
                    Ok(granted) if !granted.is_zero() => {
                        refresh_interval = Duration::from_secs((granted.as_secs() / 2).clamp(1, 240));
                    }
                    _ => {
                        allocation.mark_dead();
                        break;
                    }
                }
                if allocation.is_dead() {
                    break;
                }
                let permitted = allocation.mux.permitted(allocation.server);
                let _ = allocation.permit(&permitted).await;
                for peer in allocation.mux.channel_peers(allocation.server) {
                    let _ = allocation.bind(peer).await;
                }
            }
        });
        Ok(allocation)
    }

    /// The relay's realm and nonce as last seen, for the next allocation on this relay.
    pub fn realm(&self) -> Realm {
        let auth = self.auth.lock().unwrap();
        Realm { realm: auth.realm.clone(), nonce: auth.nonce.clone() }
    }

    pub fn username(&self) -> &str {
        &self.username
    }

    /// Installs permissions for `ips` in one request (RFC 8656 CreatePermission), so datagrams from them reach
    /// us and ours reach them as Send indications before any channel is bound. At most 16 per request.
    pub async fn permit(&self, ips: &[IpAddr]) -> Result<(), String> {
        let family: Vec<IpAddr> = ips.iter().copied().filter(|ip| ip.is_ipv4() == self.relayed.is_ipv4()).collect();
        for chunk in family.chunks(16) {
            self.authed(|| {
                let mut m = Message::request(stun::CREATE_PERMISSION);
                for ip in chunk {
                    let xor = stun::encode_xor_address(SocketAddr::new(*ip, 0), &m.txid);
                    m.add(stun::ATTR_XOR_PEER_ADDRESS, xor);
                }
                m
            })
            .await?;
            self.mux.permit(self.server, chunk);
        }
        Ok(())
    }

    /// Sends an authenticated request, retrying once on a stale nonce (438) or a new realm (401).
    async fn authed(&self, build: impl Fn() -> Message) -> Result<Message, String> {
        for _ in 0..2 {
            let auth = self.auth.lock().unwrap().clone();
            let mut m = build();
            m.add(stun::ATTR_USERNAME, self.username.as_bytes().to_vec());
            m.add(stun::ATTR_REALM, auth.realm.as_bytes().to_vec());
            m.add(stun::ATTR_NONCE, auth.nonce.as_bytes().to_vec());
            let bytes = m.encode(Some(&auth.key), true);
            let (reply, _) = self.mux.transact(Path::direct(self.server), &bytes, m.txid, 5, true).await.ok_or(NO_ANSWER)?;
            match (reply.class, reply.error_code()) {
                (stun::SUCCESS, _) => return Ok(reply),
                (_, Some(437)) => return Err(MISMATCH.into()),
                (_, Some(438)) | (_, Some(401)) => {
                    let mut auth = self.auth.lock().unwrap();
                    if let Some(nonce) = reply.string(stun::ATTR_NONCE) {
                        auth.nonce = nonce;
                    }
                    if let Some(realm) = reply.string(stun::ATTR_REALM) {
                        auth.realm = realm;
                        auth.key = stun::long_term_key(&self.username, &auth.realm, &self.password);
                    }
                }
                (_, code) => return Err(format!("{REFUSED} ({code:?})")),
            }
        }
        Err(format!("{REFUSED} the credentials"))
    }

    /// Refreshes the allocation; when that fails it is marked dead, so the node stops handing it to sessions and asks
    /// for another relay if its credentials expired. False when it died.
    pub async fn refresh_or_die(&self, lifetime: u32) -> bool {
        if self.refresh(lifetime).await.is_ok() {
            return true;
        }
        self.mark_dead();
        false
    }

    /// Marks the allocation dead and stops its background refresh task.
    pub fn mark_dead(&self) {
        self.dead.store(true, Ordering::Release);
        self.stop.send_replace(true);
    }

    /// Marks the allocation dead and stops its background refresh task, returning `true` only on the
    /// transition from live to dead.
    pub fn claim_dead(&self) -> bool {
        let was_dead = self.dead.swap(true, Ordering::AcqRel);
        self.stop.send_replace(true);
        !was_dead
    }

    /// A refresh failed: it lapses on the relay and must not be used again.
    pub fn is_dead(&self) -> bool {
        self.dead.load(Ordering::Acquire)
    }

    #[cfg(test)]
    pub(crate) fn new_for_test(mux: Arc<Mux>, server: SocketAddr, relay_id: &str) -> Arc<Allocation> {
        let (stop, _) = watch::channel(false);
        Arc::new(Allocation {
            id: next_turn_id(),
            mux,
            server: canonical(server),
            relay_id: relay_id.to_string(),
            username: "test".into(),
            password: "secret".into(),
            auth: Mutex::new(Auth::default()),
            relayed: canonical(server),
            mapped: canonical(server),
            lifetime: Duration::from_secs(600),
            dead: AtomicBool::new(false),
            stop,
        })
    }

    async fn refresh_lifetime(&self, lifetime: u32) -> Result<Duration, String> {
        let reply = self
            .authed(|| {
                let mut m = Message::request(stun::REFRESH);
                m.add(stun::ATTR_LIFETIME, lifetime.to_be_bytes().to_vec());
                m
            })
            .await?;
        Ok(Duration::from_secs(u64::from(reply.u32(stun::ATTR_LIFETIME).unwrap_or(lifetime))))
    }

    pub async fn refresh(&self, lifetime: u32) -> Result<(), String> {
        self.refresh_lifetime(lifetime).await.map(|_| ())
    }

    /// Binds a channel to `peer` (which also installs the permission). Idempotent.
    pub async fn bind(&self, peer: SocketAddr) -> Result<(), String> {
        let peer = canonical(peer);
        let Some(number) = self.mux.try_channel_for(self.server, peer) else {
            return Err("no free turn channel".into());
        };
        struct ReserveGuard<'a> {
            mux: &'a Mux,
            server: SocketAddr,
            peer: SocketAddr,
            number: u16,
            armed: bool,
        }
        impl Drop for ReserveGuard<'_> {
            fn drop(&mut self) {
                if self.armed {
                    self.mux.unreserve_channel(self.server, self.peer, self.number);
                }
            }
        }
        let mut guard = ReserveGuard { mux: &self.mux, server: self.server, peer, number, armed: true };
        let txid_peer = peer;
        self.authed(|| {
            let mut m = Message::request(stun::CHANNEL_BIND);
            let mut channel = number.to_be_bytes().to_vec();
            channel.extend_from_slice(&[0, 0]);
            m.add(stun::ATTR_CHANNEL_NUMBER, channel);
            let xor = stun::encode_xor_address(txid_peer, &m.txid);
            m.add(stun::ATTR_XOR_PEER_ADDRESS, xor);
            m
        })
        .await?;
        guard.armed = false;
        self.mux.bound(self.server, peer, number);
        Ok(())
    }

    /// Ends the allocation (Refresh with lifetime 0) and stops routing through it.
    pub async fn release(&self) {
        self.mark_dead();
        let _ = self.refresh(0).await;
        self.mux.remove_turn_if(self.server, self.id);
    }
}

/// A STUN Binding request to a server: the address it sees us as (server-reflexive), and the round trip.
pub async fn reflexive(mux: &Mux, server: SocketAddr) -> Option<(SocketAddr, Duration)> {
    let m = Message::request(stun::BINDING);
    let started = std::time::Instant::now();
    let (reply, _) = mux.transact(Path::direct(server), &m.encode(None, true), m.txid, 3, true).await?;
    let mapped = reply.xor_address(stun::ATTR_XOR_MAPPED_ADDRESS)?;
    Some((canonical(mapped), started.elapsed()))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A relay on loopback that asks for credentials, allocates, and refuses every refresh (as for a revoked
    /// credential).
    fn refusing_relay() -> SocketAddr {
        let socket = std::net::UdpSocket::bind("127.0.0.1:0").unwrap();
        let addr = socket.local_addr().unwrap();
        std::thread::spawn(move || {
            let mut buf = [0u8; 2048];
            while let Ok((n, from)) = socket.recv_from(&mut buf) {
                let Some(m) = Message::decode(&buf[..n]) else { continue };
                let reply = match m.method {
                    stun::ALLOCATE if !m.has(stun::ATTR_USERNAME) => {
                        let mut r = Message::new(stun::ALLOCATE, stun::ERROR, m.txid);
                        r.add(stun::ATTR_ERROR_CODE, vec![0, 0, 4, 1]);
                        r.add(stun::ATTR_REALM, b"test".to_vec());
                        r.add(stun::ATTR_NONCE, b"nonce".to_vec());
                        r
                    }
                    stun::ALLOCATE => {
                        let mut r = Message::new(stun::ALLOCATE, stun::SUCCESS, m.txid);
                        r.add(stun::ATTR_XOR_RELAYED_ADDRESS, stun::encode_xor_address("192.0.2.10:50000".parse().unwrap(), &m.txid));
                        r.add(stun::ATTR_XOR_MAPPED_ADDRESS, stun::encode_xor_address(from, &m.txid));
                        r.add(stun::ATTR_LIFETIME, 600u32.to_be_bytes().to_vec());
                        r
                    }
                    method => {
                        let mut r = Message::new(method, stun::ERROR, m.txid);
                        r.add(stun::ATTR_ERROR_CODE, vec![0, 0, 4, 3]);
                        r
                    }
                };
                let _ = socket.send_to(&reply.encode(None, true), from);
            }
        });
        addr
    }

    #[tokio::test]
    async fn an_allocation_whose_refresh_fails_is_dead() {
        // Review of PR #67: after a revoked credential the refresh task stopped but the allocation stayed in use.
        let mux = Mux::bind(0).unwrap();
        let relay = refusing_relay();
        let allocation = Allocation::allocate_with(mux, relay, "test", "user", "secret", None).await.expect("allocated");
        assert!(!allocation.is_dead());
        assert!(!allocation.refresh_or_die(600).await);
        assert!(allocation.is_dead());
    }

    #[test]
    fn urls() {
        assert_eq!(parse_udp_url("turn:relay-in.example.invalid:3478?transport=udp"), Some(("relay-in.example.invalid".into(), 3478)));
        assert_eq!(parse_udp_url("turn:192.0.2.1"), Some(("192.0.2.1".into(), 3478)));
        assert_eq!(parse_udp_url("turn:[2001:db8::1]:3478"), Some(("2001:db8::1".into(), 3478)));
        assert_eq!(parse_udp_url("turn:[2001:db8::1]"), Some(("2001:db8::1".into(), 3478)));
        assert_eq!(parse_udp_url("turn:2001:db8::1"), Some(("2001:db8::1".into(), 3478)));
        assert_eq!(parse_udp_url("turn:[2001:db8::1"), None);
        assert_eq!(parse_udp_url("turn:[]:3478"), None);
        assert_eq!(parse_udp_url("turn:[not-ipv6]:3478"), None);
        assert_eq!(parse_udp_url("turn:a:0"), None);
        assert_eq!(parse_udp_url("turn:[2001:db8::1]:0"), None);
        assert_eq!(parse_udp_url("turn:a:+3478"), None);
        assert_eq!(parse_udp_url("turn:[2001:db8::1]:+3478"), None);
        assert_eq!(parse_udp_url("turn:a:65536"), None);
        assert_eq!(parse_udp_url("turn:a:"), None);
        assert_eq!(parse_udp_url("turn:relay.example.com:3478:extra"), None);
        assert_eq!(parse_udp_url("turn:foo:bar:baz"), None);
        assert_eq!(parse_udp_url("turn:a:3478?transport=tcp"), None);
        assert_eq!(parse_udp_url("turns:a:5349?transport=tcp"), None);
    }
}
