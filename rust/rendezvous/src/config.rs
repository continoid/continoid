//! `continoid-rendezvous.toml`: the one settings file. Only secrets come from the environment.

use serde::Deserialize;
use std::collections::HashMap;

#[derive(Clone, Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Config {
    pub server: Server,
    #[serde(default)]
    pub limits: Limits,
    #[serde(default)]
    pub relays: Vec<Relay>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Server {
    /// Address the WebSocket and health endpoints listen on, for example `0.0.0.0:8080`.
    pub listen: String,
    /// Read the client address from `X-Real-IP` (set by the host nginx). Off when clients connect directly.
    #[serde(default)]
    pub trust_proxy: bool,
    /// Deployment name shown by `/v1/status` (`production`, `staging`, `local`).
    #[serde(default = "default_environment")]
    pub environment: String,
    /// The host name clients connect to (`connect.example.invalid`). A single-flight sign-in signs it, so a
    /// signature made for another service is refused. Unset: no single-flight sign-ins (the challenge only).
    #[serde(default)]
    pub public_host: Option<String>,
}

fn default_environment() -> String {
    "local".into()
}

#[derive(Clone, Debug, Deserialize)]
#[serde(deny_unknown_fields, default)]
pub struct Limits {
    pub max_ids: usize,
    pub sockets_per_node: usize,
    pub signals_per_minute: u32,
    pub grants_per_hour: u32,
    pub connections_per_ip: usize,
    pub max_connections: usize,
    /// Proof-of-work bits asked of every node (0 = off).
    pub pow_bits: u32,
    pub grant_lifetime_s: u64,
    /// How long a node's warm relay credentials last (it re-asks before then).
    pub warm_grant_lifetime_s: u64,
    pub auth_timeout_s: u64,
    /// Messages one connection may send a minute (signals have their own lower limit); past it they are dropped,
    /// and past twice it the connection closes. Every message takes the hub's one lock.
    pub messages_per_minute: u32,
    /// Session grants remembered for the other side's claim: in all (the oldest makes room), and per address group
    /// (an IPv4 address or an IPv6 /64; past it a grant is still given, just not remembered).
    pub max_pending: usize,
    pub pending_per_ip: usize,
    /// Connections that may hold one rendezvous ID (a pair is two nodes of at most three sockets each).
    pub sockets_per_rdv: usize,
}

impl Default for Limits {
    fn default() -> Self {
        Limits {
            max_ids: 64,
            sockets_per_node: 3,
            signals_per_minute: 120,
            grants_per_hour: 120,
            connections_per_ip: 32,
            max_connections: 20_000,
            pow_bits: 0,
            grant_lifetime_s: 7_200,
            warm_grant_lifetime_s: 43_200,
            auth_timeout_s: 10,
            messages_per_minute: 600,
            max_pending: 100_000,
            pending_per_ip: 1_000,
            sockets_per_rdv: 8,
        }
    }
}

#[derive(Clone, Debug, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Relay {
    pub id: String,
    pub kind: String,
    /// The TURN endpoints sent to clients.
    pub urls: Vec<String>,
    /// coturn: the environment variable holding this relay's `static-auth-secret`.
    #[serde(default)]
    pub secret_env: String,
    /// `host:port` where the relay's STUN answers, for `welcome` (default: the first UDP TURN URL).
    #[serde(default)]
    pub stun: Option<String>,
    #[serde(default)]
    pub penalty_ms: u32,
    #[serde(default = "default_kbps")]
    pub max_kbps: u32,
    /// base64 SHA-256 of the relay's TLS public key, for `turns:` URLs.
    #[serde(default)]
    pub spki: Option<String>,
    #[serde(default = "yes")]
    pub enabled: bool,
}

fn parse_port(p: &str) -> Option<u16> {
    if p.is_empty() || !p.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let port: u16 = p.parse().ok()?;
    (port > 0).then_some(port)
}

impl Relay {
    /// `host:port` of the relay's STUN listener: `stun` if set, else the first UDP TURN URL.
    pub fn stun(&self) -> Option<String> {
        if let Some(stun) = self.stun.as_ref().filter(|s| !s.is_empty()) {
            return Some(stun.clone());
        }
        self.urls.iter().find_map(|u| {
            let rest = u.strip_prefix("turn:")?;
            let (hostport, query) = rest.split_once('?').unwrap_or((rest, ""));
            if !query.is_empty() && query != "transport=udp" {
                return None;
            }
            if let Some(after_open) = hostport.strip_prefix('[') {
                let (addr, tail) = after_open.split_once(']')?;
                if addr.is_empty() || addr.parse::<std::net::Ipv6Addr>().is_err() {
                    return None;
                }
                return if tail.is_empty() {
                    Some(format!("[{addr}]:3478"))
                } else if tail.strip_prefix(':').is_some_and(|p| parse_port(p).is_some()) {
                    Some(hostport.to_string())
                } else {
                    None
                };
            }
            if hostport.parse::<std::net::Ipv6Addr>().is_ok() {
                return Some(format!("[{hostport}]:3478"));
            }
            if hostport.is_empty() {
                return None;
            }
            match hostport.rsplit_once(':') {
                Some((h, p)) if !h.is_empty() && !h.contains(':') && parse_port(p).is_some() => Some(hostport.to_string()),
                Some(_) => None,
                None => Some(format!("{hostport}:3478")),
            }
        })
    }
}

fn default_kbps() -> u32 {
    50_000
}

fn yes() -> bool {
    true
}

/// Normalizes `server.public_host` to match client `normalized_authority`: lowercase host, default `:443`/`:80` stripped.
pub fn normalize_public_host(raw: &str) -> String {
    try_normalize_public_host(raw).unwrap_or_else(|_| raw.trim().to_ascii_lowercase())
}

fn try_normalize_public_host(raw: &str) -> Result<String, String> {
    let lower = raw.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return Err("server.public_host must not be empty".into());
    }
    if let Some(after_open) = lower.strip_prefix('[') {
        let Some((addr, tail)) = after_open.split_once(']') else {
            return Err(format!("server.public_host {raw:?} has an unclosed IPv6 literal"));
        };
        if addr.parse::<std::net::Ipv6Addr>().is_err() {
            return Err(format!("server.public_host {raw:?} has an invalid IPv6 literal"));
        }
        if tail.is_empty() {
            return Ok(format!("[{addr}]"));
        }
        let Some(port) = tail.strip_prefix(':').and_then(parse_port) else {
            return Err(format!("server.public_host {raw:?} has an invalid port"));
        };
        return Ok(if matches!(port, 80 | 443) { format!("[{addr}]") } else { format!("[{addr}]:{port}") });
    }
    match lower.rsplit_once(':') {
        Some((host, tail)) if !host.is_empty() && !host.contains(':') => match parse_port(tail) {
            Some(80 | 443) => Ok(host.to_string()),
            Some(port) => Ok(format!("{host}:{port}")),
            None => Err(format!("server.public_host {raw:?} has an invalid port")),
        },
        Some(_) => Err(format!("server.public_host {raw:?} is invalid")),
        None => Ok(lower),
    }
}

impl Config {
    pub fn parse(text: &str) -> Result<Config, String> {
        let mut config: Config = toml::from_str(text).map_err(|e| e.to_string())?;
        config.server.public_host = match config.server.public_host {
            Some(h) => Some(try_normalize_public_host(&h)?),
            None => None,
        };
        for relay in &config.relays {
            if relay.kind != "coturn" {
                return Err(format!("relay {}: kind {} is not supported", relay.id, relay.kind));
            }
            if relay.secret_env.is_empty() {
                return Err(format!("relay {}: no secret_env", relay.id));
            }
            if relay.urls.is_empty() {
                return Err(format!("relay {}: no urls", relay.id));
            }
        }
        Ok(config)
    }

    /// Each enabled coturn relay's secret, read from its environment variable. Relays without one are skipped.
    pub fn secrets(&self, env: impl Fn(&str) -> Option<String>) -> HashMap<String, Vec<u8>> {
        self.relays
            .iter()
            .filter(|r| r.enabled)
            .filter_map(|r| env(&r.secret_env).filter(|s| !s.is_empty()).map(|s| (r.id.clone(), s.into_bytes())))
            .collect()
    }

}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_example() {
        let config = Config::parse(include_str!("../../../server/rendezvous/continoid-rendezvous.toml")).unwrap();
        assert!(config.relays.is_empty());
        assert_eq!(config.limits.max_ids, 64);
        assert!(config.secrets(|_| None).is_empty());
        let local = Config::parse(include_str!("../../../server/local/continoid-rendezvous.local.toml")).unwrap();
        let secrets = local.secrets(|name| (name == "TURN_SECRET_LOCAL").then(|| "x".to_string()));
        assert_eq!(secrets.len(), 1);
    }

    #[test]
    fn validates_relay_kind_and_secret() {
        assert!(Config::parse("[server]\nlisten='x'\n[[relays]]\nid='a'\nkind='coturn'\nurls=['turn:a']\n").is_err(), "coturn needs secret_env");
        assert!(Config::parse("[server]\nlisten='x'\n[[relays]]\nid='a'\nkind='other'\nurls=['turn:a']\nsecret_env='A'\n").is_err());
    }

    #[test]
    fn stun_addresses() {
        let relay = |url: &str| Relay { id: "x".into(), kind: "coturn".into(), urls: vec![url.into()], secret_env: "X".into(), stun: None, penalty_ms: 0, max_kbps: 1, spki: None, enabled: true };
        assert_eq!(relay("turn:relay-sg.example.invalid:3478?transport=udp").stun().as_deref(), Some("relay-sg.example.invalid:3478"));
        assert_eq!(relay("turn:a").stun().as_deref(), Some("a:3478"));
        assert_eq!(relay("turn:2001:db8::1").stun().as_deref(), Some("[2001:db8::1]:3478"));
        assert_eq!(relay("turn:[2001:db8::1]").stun().as_deref(), Some("[2001:db8::1]:3478"));
        assert_eq!(relay("turn:[2001:db8::1]:5349").stun().as_deref(), Some("[2001:db8::1]:5349"));
        assert_eq!(relay("turn:[2001:db8::1").stun(), None);
        assert_eq!(relay("turn:[]:3478").stun(), None);
        assert_eq!(relay("turn:[not-ipv6]:3478").stun(), None);
        assert_eq!(relay("turn:a:0").stun(), None);
        assert_eq!(relay("turn:[2001:db8::1]:0").stun(), None);
        assert_eq!(relay("turn:a:+3478").stun(), None);
        assert_eq!(relay("turn:[2001:db8::1]:+3478").stun(), None);
        assert_eq!(relay("turn:a:65536").stun(), None);
        assert_eq!(relay("turn:a:").stun(), None);
        assert_eq!(relay("turn:a:b:3478").stun(), None);
        assert_eq!(relay("turns:a:5349?transport=tcp").stun(), None);
    }

    #[test]
    fn normalizes_public_host() {
        assert_eq!(normalize_public_host("CONNECT.Example.INVALID:443"), "connect.example.invalid");
        assert_eq!(normalize_public_host("CONNECT.Example.INVALID:80"), "connect.example.invalid");
        assert_eq!(normalize_public_host("CONNECT.Example.INVALID:8443"), "connect.example.invalid:8443");
        assert_eq!(normalize_public_host("[2001:DB8::1]:443"), "[2001:db8::1]");
        assert_eq!(normalize_public_host("[::1]:80"), "[::1]");
        assert_eq!(normalize_public_host("[::1]:8080"), "[::1]:8080");
        assert_eq!(normalize_public_host("  connect.example  "), "connect.example");
        let config = Config::parse("[server]\nlisten='127.0.0.1:0'\npublic_host='CONNECT.Example:443'\n").unwrap();
        assert_eq!(config.server.public_host.as_deref(), Some("connect.example"));
        assert!(Config::parse("[server]\nlisten='127.0.0.1:0'\npublic_host='connect.example:0'\n").is_err());
        assert!(Config::parse("[server]\nlisten='127.0.0.1:0'\npublic_host='connect.example:99999'\n").is_err());
        assert!(Config::parse("[server]\nlisten='127.0.0.1:0'\npublic_host='[::1]:0'\n").is_err());
    }

    #[test]
    fn rejects_unknown() {
        assert!(Config::parse("[server]\nlisten='x'\nnope=1").is_err());
    }
}
