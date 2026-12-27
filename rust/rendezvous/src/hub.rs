//! Presence, sealed signal forwarding and relay grants, independent of the socket layer.
//!
//! Kept in memory only (spec 6.7): which connection holds which rendezvous ID, pending grants and
//! rate-limit counters. Nothing here is logged with an address, an ID or a body.
//!
use crate::config::{Config, Relay};
use continoid_connect_proto::rdv::{self, Msg, RelayGrant, RelayInfo, WarmRequest};
use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};
use std::net::IpAddr;
use std::time::{Duration, Instant};
use tokio::sync::mpsc;

pub type ConnId = u64;

pub struct Conn {
    pub node_id: String,
    pub tx: mpsc::Sender<String>,
    pub ids: HashSet<String>,
    signals: Window,
    /// Every message, and how many were dropped past the limit in a row.
    messages: Window,
    dropped: u32,
    /// The client address group used for the per-address cap on pending grants.
    ip: Option<IpAddr>,
}

/// An IPv4 address, or the /64 an IPv6 address is in (one household or one server gets a whole /64).
pub fn ip_group(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V6(v6) => match v6.to_ipv4_mapped() {
            Some(v4) => IpAddr::V4(v4),
            None => IpAddr::V6(std::net::Ipv6Addr::from(u128::from(v6) & !((1u128 << 64) - 1))),
        },
        v4 => v4,
    }
}

/// A fixed window counter.
struct Window {
    start: Instant,
    count: u32,
    length: Duration,
}

impl Window {
    fn new(length: Duration) -> Self {
        Self::new_at(length, Instant::now())
    }

    fn new_at(length: Duration, start: Instant) -> Self {
        Window { start, count: 0, length }
    }

    /// Counts one event; false when the window already holds `limit`.
    fn hit(&mut self, limit: u32, now: Instant) -> bool {
        if now.duration_since(self.start) >= self.length {
            self.start = now;
            self.count = 0;
        }
        if self.count >= limit {
            return false;
        }
        self.count += 1;
        true
    }

    fn retry_after(&self, now: Instant) -> u64 {
        self.length.saturating_sub(now.duration_since(self.start)).as_millis() as u64
    }

    fn expired(&self, now: Instant) -> bool {
        now.saturating_duration_since(self.start) >= self.length
    }
}

struct PendingGrant {
    relay: String,
    expires: Instant,
    /// The address group of the connection that made it, for the per-address cap.
    group: Option<IpAddr>,
}

/// Expired pending grants and rate windows are swept at most once per second.
const SWEEP_EVERY: Duration = Duration::from_secs(1);
/// Upper bound on tracked per-node and per-address-group grant rate windows (1-hour lifetime).
const MAX_GRANT_WINDOWS: usize = 100_000;
/// Multiplier over `grants_per_hour` applied per address group (/64 for IPv6) so ephemeral node keys cannot
/// exhaust the hourly grant table or bypass grant rate limiting when `pow_bits == 0`.
const GRANTS_PER_GROUP_FACTOR: u32 = 16;
/// Multiplier over `grants_per_hour` applied per IPv6 `/48` prefix so one routed allocation (up to 65,536 `/64`s)
/// cannot churn `BoundedWindows` or evade grant rate limiting when `pow_bits == 0`.
const GRANTS_PER_V6_PREFIX_FACTOR: u32 = 64;

/// The `/48` prefix of a native IPv6 address (IPv4 and IPv4-mapped addresses return `None`).
fn ipv6_prefix_48(ip: IpAddr) -> Option<IpAddr> {
    match ip {
        IpAddr::V6(v6) if v6.to_ipv4_mapped().is_none() => {
            Some(IpAddr::V6(std::net::Ipv6Addr::from(u128::from(v6) & !((1u128 << 80) - 1))))
        }
        _ => None,
    }
}

/// Bounded map of fixed-duration rate windows ordered by window start for amortized expiry and hard capping.
/// When full after pruning expired entries, evicts unsaturated (below-limit) windows before rate-limited ones.
struct BoundedWindows<K: Eq + std::hash::Hash + Clone> {
    entries: HashMap<K, Window>,
    order: VecDeque<(Instant, K)>,
    unsaturated: VecDeque<(Instant, K)>,
    length: Duration,
    cap: usize,
}

impl<K: Eq + std::hash::Hash + Clone> BoundedWindows<K> {
    fn new(length: Duration, cap: usize) -> Self {
        BoundedWindows { entries: HashMap::new(), order: VecDeque::new(), unsaturated: VecDeque::new(), length, cap }
    }

    /// Returns whether `hit` would allow an event for `key` without inserting or evicting any entry.
    fn would_allow(&self, key: &K, limit: u32, now: Instant) -> bool {
        match self.entries.get(key) {
            Some(window) if !window.expired(now) => window.count < limit,
            _ => limit > 0,
        }
    }

    /// Read-only `retry_after_ms` for a key denied by `would_allow`.
    fn retry_after(&self, key: &K, now: Instant) -> u64 {
        match self.entries.get(key) {
            Some(window) if !window.expired(now) => window.retry_after(now),
            _ => self.length.as_millis() as u64,
        }
    }

    /// Records one hit against `key`, returning `Err(retry_after_ms)` when already at `limit`.
    fn hit(&mut self, key: K, limit: u32, now: Instant) -> Result<(), u64> {
        if limit == 0 {
            return Err(self.length.as_millis() as u64);
        }
        let inserted = if !self.entries.contains_key(&key) {
            self.prune_expired(now);
            while self.entries.len() >= self.cap {
                if !self.evict_unsaturated(limit) {
                    let Some((start, oldest)) = self.order.pop_front() else { break };
                    if self.entries.get(&oldest).is_some_and(|w| w.start == start) {
                        self.entries.remove(&oldest);
                    }
                }
            }
            self.entries.insert(key.clone(), Window::new_at(self.length, now));
            self.order.push_back((now, key.clone()));
            true
        } else {
            false
        };
        let window = self.entries.get_mut(&key).expect("inserted window");
        let prev_start = window.start;
        if !window.hit(limit, now) {
            return Err(window.retry_after(now));
        }
        let reset = window.start != prev_start;
        let still_under = window.count < limit;
        if reset {
            self.order.push_back((window.start, key.clone()));
        }
        if (inserted || reset) && still_under {
            self.unsaturated.push_back((window.start, key));
        }
        self.compact(Some(limit));
        Ok(())
    }

    fn evict_unsaturated(&mut self, limit: u32) -> bool {
        while let Some((start, victim)) = self.unsaturated.pop_front() {
            if self.entries.get(&victim).is_some_and(|w| w.start == start && w.count < limit) {
                self.entries.remove(&victim);
                return true;
            }
        }
        false
    }

    fn prune_expired(&mut self, now: Instant) {
        while self.order.front().is_some_and(|(start, _)| now.saturating_duration_since(*start) >= self.length) {
            let (start, key) = self.order.pop_front().expect("front");
            if self.entries.get(&key).is_some_and(|w| w.start == start && w.expired(now)) {
                self.entries.remove(&key);
            }
        }
        while self.unsaturated.front().is_some_and(|(start, _)| now.saturating_duration_since(*start) >= self.length) {
            self.unsaturated.pop_front();
        }
    }

    fn compact(&mut self, limit: Option<u32>) {
        if self.order.len() > 2 * self.entries.len() + 1_024 {
            let entries = &self.entries;
            self.order.retain(|(start, k)| entries.get(k).is_some_and(|w| w.start == *start));
        }
        if let Some(limit) = limit {
            if self.unsaturated.len() > 2 * self.entries.len() + 1_024 {
                let entries = &self.entries;
                self.unsaturated.retain(|(start, k)| entries.get(k).is_some_and(|w| w.start == *start && w.count < limit));
            }
        }
    }

    #[cfg(test)]
    fn len(&self) -> usize {
        self.entries.len()
    }

    #[cfg(test)]
    fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }
}

pub struct Hub {
    config: Config,
    secrets: HashMap<String, Vec<u8>>,
    conns: HashMap<ConnId, Conn>,
    by_rdv: HashMap<String, HashSet<ConnId>>,
    sockets_per_node: HashMap<String, usize>,
    grants_per_node: BoundedWindows<String>,
    grants_per_group: BoundedWindows<IpAddr>,
    grants_per_prefix: BoundedWindows<IpAddr>,
    pending: HashMap<(String, String), PendingGrant>,
    /// Pending grants in the order they expire (a refreshed one leaves a stale entry, skipped), and how many each
    /// address group holds.
    pending_order: VecDeque<(Instant, (String, String))>,
    pending_per_group: HashMap<IpAddr, usize>,
    swept_at: Instant,
    next_id: ConnId,
    pub counters: Counters,
}

#[derive(Default, Clone, Debug, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Counters {
    pub signals_forwarded: u64,
    pub signals_undeliverable: u64,
    pub grants: u64,
    pub denied: u64,
    pub rejected_auth: u64,
    pub warm_grants: u64,
    pub reclaimed: u64,
    /// Sign-ins that took the single flight (hello in the upgrade request).
    pub fast_hellos: u64,
    /// Messages dropped by the per-connection limit; session grants not remembered for a claim (an address group
    /// past its share) and remembered ones dropped to make room.
    pub messages_dropped: u64,
    pub pending_skipped: u64,
    pub pending_evicted: u64,
}

/// What a connection must do after a message.
#[derive(Debug, PartialEq)]
pub enum Outcome {
    Continue,
    Close,
}

impl Hub {
    pub fn new(config: Config, secrets: HashMap<String, Vec<u8>>) -> Self {
        Hub {
            config,
            secrets,
            conns: HashMap::new(),
            by_rdv: HashMap::new(),
            sockets_per_node: HashMap::new(),
            grants_per_node: BoundedWindows::new(Duration::from_secs(3_600), MAX_GRANT_WINDOWS),
            grants_per_group: BoundedWindows::new(Duration::from_secs(3_600), MAX_GRANT_WINDOWS),
            grants_per_prefix: BoundedWindows::new(Duration::from_secs(3_600), MAX_GRANT_WINDOWS),
            pending: HashMap::new(),
            pending_order: VecDeque::new(),
            pending_per_group: HashMap::new(),
            swept_at: Instant::now(),
            next_id: 1,
            counters: Counters::default(),
        }
    }

    pub fn configured(&self, relay: &str) -> bool {
        self.secrets.contains_key(relay)
    }

    pub fn config(&self) -> &Config {
        &self.config
    }

    pub fn connections(&self) -> usize {
        self.conns.len()
    }

    pub fn nodes(&self) -> usize {
        self.sockets_per_node.len()
    }

    /// [Hub::join_with] without an address.
    #[cfg(test)]
    pub fn join(&mut self, node_id: String, tx: mpsc::Sender<String>) -> Option<ConnId> {
        self.join_with(node_id, tx, None)
    }

    /// Admits an authenticated node with the address it connected from, or
    /// `None` when it already holds its socket allowance.
    pub fn join_with(&mut self, node_id: String, tx: mpsc::Sender<String>, ip: Option<IpAddr>) -> Option<ConnId> {
        let sockets = self.sockets_per_node.entry(node_id.clone()).or_insert(0);
        if *sockets >= self.config.limits.sockets_per_node || self.conns.len() >= self.config.limits.max_connections {
            if *sockets == 0 {
                self.sockets_per_node.remove(&node_id);
            }
            return None;
        }
        *sockets += 1;
        let id = self.next_id;
        self.next_id += 1;
        self.conns.insert(
            id,
            Conn {
                node_id,
                tx,
                ids: HashSet::new(),
                signals: Window::new(Duration::from_secs(60)),
                messages: Window::new(Duration::from_secs(60)),
                dropped: 0,
                ip: ip.map(ip_group),
            },
        );
        Some(id)
    }

    pub fn leave(&mut self, id: ConnId) {
        let Some((node, ids)) = self.conns.get(&id).map(|c| (c.node_id.clone(), c.ids.clone())) else { return };
        for rdv in ids.iter() {
            self.unlink(id, &node, rdv);
        }
        let Some(conn) = self.conns.remove(&id) else { return };
        if let Some(count) = self.sockets_per_node.get_mut(&conn.node_id) {
            *count -= 1;
            if *count == 0 {
                self.sockets_per_node.remove(&conn.node_id);
            }
        }
    }

    pub fn handle(&mut self, id: ConnId, msg: Msg) -> Outcome {
        let now = Instant::now();
        if now.saturating_duration_since(self.swept_at) >= SWEEP_EVERY {
            self.sweep(now);
        }
        // One lock serves every connection, so each message counts, whatever it is.
        let limit = self.config.limits.messages_per_minute;
        let Some(conn) = self.conns.get_mut(&id) else { return Outcome::Close };
        if !conn.messages.hit(limit, now) {
            conn.dropped = conn.dropped.saturating_add(1);
            self.counters.messages_dropped += 1;
            if conn.dropped > limit {
                return Outcome::Close;
            }
            if conn.dropped == 1 {
                let retry = conn.messages.retry_after(now);
                self.send(id, Msg::Error { code: "rate_limited".into(), retry_after_ms: Some(retry) });
            }
            return Outcome::Continue;
        }
        conn.dropped = 0;
        match msg {
            Msg::Register { ids } => self.register(id, ids),
            Msg::Signal { rdv, side, sid, body } => self.signal(id, rdv, side, sid, body, now),
            Msg::RelayRequest { rdv, sid, side, rtts, exclude, .. } => self.relay(id, rdv, sid, side, rtts, exclude.unwrap_or_default(), false, now),
            Msg::RelayClaim { rdv, sid, side } => self.relay(id, rdv, sid, side, None, Vec::new(), true, now),
            Msg::RelayWarm { request } => self.warm(id, request, now),
            Msg::RelayRelease { .. } => Outcome::Continue,
            _ => {
                self.send(id, Msg::Error { code: "bad_request".into(), retry_after_ms: None });
                Outcome::Continue
            }
        }
    }

    /// Drops expired pending grants and rate windows of nodes that went quiet.
    fn sweep(&mut self, now: Instant) {
        self.swept_at = now;
        while self.pending_order.front().is_some_and(|(at, _)| *at <= now) {
            let (_, key) = self.pending_order.pop_front().expect("front");
            if self.pending.get(&key).is_some_and(|p| p.expires <= now) {
                self.forget_pending(&key);
            }
        }
        self.grants_per_node.prune_expired(now);
        self.grants_per_group.prune_expired(now);
        self.grants_per_prefix.prune_expired(now);
    }

    /// Checks per-node and per-address-group hourly grant allowances before mutating either window.
    fn allow_grant(&mut self, id: ConnId, sid: &str, now: Instant) -> Option<(String, Option<IpAddr>)> {
        let (node, ip) = (self.conns[&id].node_id.clone(), self.conns[&id].ip);
        let limit = self.config.limits.grants_per_hour;
        if !self.grants_per_node.would_allow(&node, limit, now) {
            let retry = self.grants_per_node.retry_after(&node, now);
            self.counters.denied += 1;
            self.send(id, Msg::RelayDenied { sid: sid.into(), code: "rate_limited".into(), retry_after_ms: retry });
            return None;
        }
        if let Some(group) = ip {
            let group_limit = limit.saturating_mul(GRANTS_PER_GROUP_FACTOR);
            if !self.grants_per_group.would_allow(&group, group_limit, now) {
                let retry = self.grants_per_group.retry_after(&group, now);
                self.counters.denied += 1;
                self.send(id, Msg::RelayDenied { sid: sid.into(), code: "rate_limited".into(), retry_after_ms: retry });
                return None;
            }
        }
        let prefix = ip.and_then(ipv6_prefix_48);
        if let Some(prefix) = prefix {
            let prefix_limit = limit.saturating_mul(GRANTS_PER_V6_PREFIX_FACTOR);
            if !self.grants_per_prefix.would_allow(&prefix, prefix_limit, now) {
                let retry = self.grants_per_prefix.retry_after(&prefix, now);
                self.counters.denied += 1;
                self.send(id, Msg::RelayDenied { sid: sid.into(), code: "rate_limited".into(), retry_after_ms: retry });
                return None;
            }
        }
        if let Err(retry) = self.grants_per_node.hit(node.clone(), limit, now) {
            self.counters.denied += 1;
            self.send(id, Msg::RelayDenied { sid: sid.into(), code: "rate_limited".into(), retry_after_ms: retry });
            return None;
        }
        if let Some(group) = ip {
            let group_limit = limit.saturating_mul(GRANTS_PER_GROUP_FACTOR);
            let _ = self.grants_per_group.hit(group, group_limit, now);
        }
        if let Some(prefix) = prefix {
            let prefix_limit = limit.saturating_mul(GRANTS_PER_V6_PREFIX_FACTOR);
            let _ = self.grants_per_prefix.hit(prefix, prefix_limit, now);
        }
        Some((node, ip))
    }

    /// Remembers which relay a session got, for the other side's claim. Only a convenience (a claim without it
    /// chooses again, and ICE pairs relays on different servers), so nothing is refused when it is full: an address
    /// group past its share is not remembered, and the oldest entry makes room for a new one.
    fn remember_pending(&mut self, key: (String, String), relay: String, expires: Instant, group: Option<IpAddr>) {
        if let Some(existing) = self.pending.get_mut(&key) {
            existing.relay = relay;
            existing.expires = expires;
            self.pending_order.push_back((expires, key));
            self.compact_pending_order();
            return;
        }
        let (per_group, max) = (self.config.limits.pending_per_ip, self.config.limits.max_pending);
        if group.is_some_and(|g| self.pending_per_group.get(&g).copied().unwrap_or(0) >= per_group) {
            self.counters.pending_skipped += 1;
            return;
        }
        while self.pending.len() >= max {
            let Some((at, oldest)) = self.pending_order.pop_front() else { break };
            if self.pending.get(&oldest).is_some_and(|p| p.expires == at) {
                self.forget_pending(&oldest);
                self.counters.pending_evicted += 1;
            }
        }
        if let Some(g) = group {
            *self.pending_per_group.entry(g).or_insert(0) += 1;
        }
        self.pending.insert(key.clone(), PendingGrant { relay, expires, group });
        self.pending_order.push_back((expires, key));
        self.compact_pending_order();
    }

    /// Refreshed grants leave stale entries behind: compact once they outnumber the live ones.
    fn compact_pending_order(&mut self) {
        if self.pending_order.len() > 2 * self.pending.len() + 1_024 {
            let pending = &self.pending;
            self.pending_order.retain(|(at, k)| pending.get(k).is_some_and(|p| p.expires == *at));
        }
    }

    fn forget_pending(&mut self, key: &(String, String)) {
        let Some(grant) = self.pending.remove(key) else { return };
        if let Some(g) = grant.group {
            if let Some(count) = self.pending_per_group.get_mut(&g) {
                *count -= 1;
                if *count == 0 {
                    self.pending_per_group.remove(&g);
                }
            }
        }
    }

    fn send(&self, id: ConnId, msg: Msg) {
        if let Some(conn) = self.conns.get(&id) {
            // Best-effort non-blocking send: drop if the connection's queue is full so one slow client never stalls the hub lock.
            let _ = conn.tx.try_send(msg.to_text());
        }
    }

    /// Other nodes (not this connection's node) registered for `rdv`.
    fn others(&self, id: ConnId, rdv: &str) -> Vec<ConnId> {
        let Some(node) = self.conns.get(&id).map(|c| c.node_id.clone()) else { return Vec::new() };
        self.by_rdv
            .get(rdv)
            .map(|set| set.iter().copied().filter(|other| self.conns.get(other).map(|c| c.node_id != node).unwrap_or(false)).collect())
            .unwrap_or_default()
    }

    fn node_holds(&self, node: &str, rdv: &str, except: Option<ConnId>) -> bool {
        self.by_rdv
            .get(rdv)
            .map(|set| set.iter().any(|c| Some(*c) != except && self.conns.get(c).map(|x| x.node_id == node).unwrap_or(false)))
            .unwrap_or(false)
    }

    fn register(&mut self, id: ConnId, ids: Vec<String>) -> Outcome {
        if ids.len() > self.config.limits.max_ids {
            self.send(id, Msg::Error { code: "too_many_ids".into(), retry_after_ms: None });
            return Outcome::Continue;
        }
        if !ids.iter().all(|r| rdv::valid_rdv(r)) {
            self.send(id, Msg::Error { code: "bad_request".into(), retry_after_ms: None });
            return Outcome::Continue;
        }
        let Some(conn) = self.conns.get(&id) else { return Outcome::Close };
        let node = conn.node_id.clone();
        let mut new: HashSet<String> = ids.into_iter().collect();
        let old = conn.ids.clone();
        // A pair is two nodes: more connections on one ID than two nodes can hold are refused, so a signal never
        // fans out to an unbounded set.
        let cap = self.config.limits.sockets_per_rdv;
        let full: Vec<String> = new.difference(&old).filter(|r| self.by_rdv.get(*r).is_some_and(|set| set.len() >= cap)).cloned().collect();
        if !full.is_empty() {
            for refused in &full {
                new.remove(refused);
            }
            self.send(id, Msg::Error { code: "too_many_ids".into(), retry_after_ms: None });
        }
        for gone in old.difference(&new) {
            self.unlink(id, &node, gone);
        }
        for added in new.difference(&old) {
            let first = !self.node_holds(&node, added, None);
            self.by_rdv.entry(added.clone()).or_default().insert(id);
            if first {
                for other in self.others(id, added) {
                    self.send(other, Msg::Presence { rdv: added.clone(), online: true });
                }
            }
        }
        if let Some(conn) = self.conns.get_mut(&id) {
            conn.ids = new.clone();
        }
        let mut online: Vec<String> = new.into_iter().filter(|r| !self.others(id, r).is_empty()).collect();
        online.sort();
        self.send(id, Msg::Registered { online });
        Outcome::Continue
    }

    fn unlink(&mut self, id: ConnId, node: &str, rdv: &str) {
        let others = self.others(id, rdv);
        if let Some(set) = self.by_rdv.get_mut(rdv) {
            set.remove(&id);
            if set.is_empty() {
                self.by_rdv.remove(rdv);
            }
        }
        if !self.node_holds(node, rdv, Some(id)) {
            for other in others {
                self.send(other, Msg::Presence { rdv: rdv.to_string(), online: false });
            }
        }
    }

    fn holds(&self, id: ConnId, rdv: &str) -> bool {
        self.conns.get(&id).map(|c| c.ids.contains(rdv)).unwrap_or(false)
    }

    fn signal(&mut self, id: ConnId, rdv: String, side: u8, sid: String, body: String, now: Instant) -> Outcome {
        if !self.holds(id, &rdv) || side > 1 || !rdv::valid_sid(&sid) || body.len() > rdv::MAX_SIGNAL_BODY {
            self.send(id, Msg::Error { code: "bad_request".into(), retry_after_ms: None });
            return Outcome::Continue;
        }
        let limit = self.config.limits.signals_per_minute;
        let Some(conn) = self.conns.get_mut(&id) else { return Outcome::Close };
        if !conn.signals.hit(limit, now) {
            let retry = conn.signals.retry_after(now);
            self.send(id, Msg::Error { code: "rate_limited".into(), retry_after_ms: Some(retry) });
            return Outcome::Continue;
        }
        let targets = self.others(id, &rdv);
        if targets.is_empty() {
            self.counters.signals_undeliverable += 1;
            self.send(id, Msg::Undeliverable { rdv, sid });
            return Outcome::Continue;
        }
        self.counters.signals_forwarded += 1;
        for target in targets {
            self.send(target, Msg::Signal { rdv: rdv.clone(), side, sid: sid.clone(), body: body.clone() });
        }
        Outcome::Continue
    }

    #[allow(clippy::too_many_arguments)]
    fn relay(&mut self, id: ConnId, rdv: String, sid: String, side: u8, rtts: Option<BTreeMap<String, u32>>, exclude: Vec<String>, claim: bool, now: Instant) -> Outcome {
        if !self.holds(id, &rdv) || side > 1 || !rdv::valid_sid(&sid) {
            self.send(id, Msg::Error { code: "bad_request".into(), retry_after_ms: None });
            return Outcome::Continue;
        }
        let Some((_, ip)) = self.allow_grant(id, &sid, now) else {
            return Outcome::Continue;
        };
        let key = (rdv.clone(), sid.clone());
        // A claim reuses the same relay when it is still available.
        let pending = self.pending.get(&key).filter(|grant| grant.expires > now);
        let chosen = match (claim, pending) {
            (true, Some(grant)) if !exclude.contains(&grant.relay) => Some(grant.relay.clone()),
            _ => self.pick(rtts.as_ref(), &exclude).map(|relay| relay.id.clone()),
        };
        let Some(relay_id) = chosen else {
            self.counters.denied += 1;
            self.send(id, Msg::RelayDenied { sid, code: "pool_exhausted".into(), retry_after_ms: 60_000 });
            return Outcome::Continue;
        };
        let lifetime = self.config.limits.grant_lifetime_s;
        self.remember_pending(key, relay_id.clone(), now + Duration::from_secs(lifetime), ip);
        let relay = self.config.relays.iter().find(|r| r.id == relay_id).expect("chosen relay").clone();
        self.send_session_grant(id, &relay, sid, side, lifetime);
        Outcome::Continue
    }

    /// A coturn session grant: TURN REST credentials for this session and side.
    fn send_session_grant(&mut self, id: ConnId, relay: &Relay, sid: String, side: u8, lifetime_s: u64) {
        let expiry = unix_ms() / 1_000 + lifetime_s;
        let (username, credential) = rdv::turn_rest_credentials(&self.secrets[&relay.id], expiry, &sid, side);
        self.counters.grants += 1;
        self.send(id, Msg::RelayGrantMsg { sid, relay: grant(relay, username, credential, expiry) });
    }

    /// A coturn warm grant: a username tied to the node, so it can reclaim the allocation after a crash.
    fn send_warm_grant(&mut self, id: ConnId, relay: &Relay, node: &str, unix_s: u64) {
        let expiry = unix_s + self.config.limits.warm_grant_lifetime_s;
        let secret = &self.secrets[&relay.id];
        let username = rdv::warm_username(secret, expiry, node);
        let credential = rdv::turn_rest_credential(secret, &username);
        self.counters.grants += 1;
        self.counters.warm_grants += 1;
        self.send(id, Msg::RelayGrantMsg { sid: rdv::WARM_SID.into(), relay: grant(relay, username, credential, expiry) });
    }

    /// The configured relay endpoints clients can probe and use.
    pub fn relay_infos(&self) -> Vec<RelayInfo> {
        self.config
            .relays
            .iter()
            .filter(|r| r.enabled && self.configured(&r.id))
            .filter_map(|r| Some(RelayInfo { id: r.id.clone(), stun: r.stun()? }))
            .collect()
    }

    /// A node's own relay credentials, kept warm across sessions (docs/connect-anywhere-latency.md): the username
    /// is tied to the node, so after a crash the node (and only it, signed in with its key) can get the
    /// credential of its earlier allocation back and end it, instead of waiting out the relay's 437.
    pub fn warm(&mut self, id: ConnId, request: WarmRequest, now: Instant) -> Outcome {
        if !self.conns.contains_key(&id) {
            return Outcome::Close;
        }
        let Some((node, _)) = self.allow_grant(id, rdv::WARM_SID, now) else {
            return Outcome::Continue;
        };
        let unix_s = unix_ms() / 1_000;
        if let Some(reclaim) = &request.reclaim {
            let found = self.config.relays.iter().find(|r| r.id == reclaim.relay && self.secrets.contains_key(&r.id)).cloned();
            if let Some(relay) = found {
                let secret = &self.secrets[&relay.id];
                // Only a username made for this node, and not expired, gets its credential back.
                if let Some(expiry) = rdv::warm_username_expiry(secret, &reclaim.username, &node).filter(|e| *e > unix_s) {
                    let credential = rdv::turn_rest_credential(secret, &reclaim.username);
                    self.counters.reclaimed += 1;
                    self.send(id, Msg::RelayGrantMsg { sid: rdv::RECLAIM_SID.into(), relay: grant(&relay, reclaim.username.clone(), credential, expiry) });
                }
            }
        }
        let exclude = request.exclude.unwrap_or_default();
        let Some(relay) = self.pick(request.rtts.as_ref(), &exclude).cloned() else {
            self.counters.denied += 1;
            self.send(id, Msg::RelayDenied { sid: rdv::WARM_SID.into(), code: "pool_exhausted".into(), retry_after_ms: 60_000 });
            return Outcome::Continue;
        };
        self.send_warm_grant(id, &relay, &node, unix_s);
        Outcome::Continue
    }

    /// The own pool: lowest round trip plus penalty among enabled coturn relays with a secret (no allowance tiers
    /// yet). Unknown round trips count as 200 ms.
    fn pick(&self, rtts: Option<&BTreeMap<String, u32>>, exclude: &[String]) -> Option<&Relay> {
        self.config
            .relays
            .iter()
            .filter(|r| r.enabled && self.secrets.contains_key(&r.id) && !exclude.contains(&r.id))
            .min_by_key(|r| rtts.and_then(|m| m.get(&r.id)).copied().unwrap_or(200).saturating_add(r.penalty_ms))
    }
}

fn grant(relay: &Relay, username: String, credential: String, expiry_unix_s: u64) -> RelayGrant {
    RelayGrant {
        id: relay.id.clone(),
        kind: relay.kind.clone(),
        urls: relay.urls.clone(),
        username,
        credential,
        spki: relay.spki.clone(),
        expires_at: expiry_unix_s * 1_000,
        max_kbps: relay.max_kbps,
    }
}

pub fn unix_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hub() -> Hub {
        let config = Config::parse(
            r#"
[server]
listen = "127.0.0.1:0"
[limits]
signals_per_minute = 2
[[relays]]
id = "bom"
kind = "coturn"
urls = ["turn:a:3478"]
secret_env = "A"
[[relays]]
id = "sin"
kind = "coturn"
urls = ["turn:b:3478"]
secret_env = "B"
penalty_ms = 10
"#,
        )
        .unwrap();
        let secrets = HashMap::from([("bom".to_string(), b"s1".to_vec()), ("sin".to_string(), b"s2".to_vec())]);
        Hub::new(config, secrets)
    }

    fn drain(rx: &mut mpsc::Receiver<String>) -> Vec<Msg> {
        let mut out = Vec::new();
        while let Ok(text) = rx.try_recv() {
            out.push(Msg::parse(&text).unwrap());
        }
        out
    }

    const RDV: &str = "AAAAAAAAAAAAAAAAAAAAAA";
    const SID: &str = "BBBBBBBBBBBBBBBBBBBBBB";

    #[test]
    fn presence_signal_and_grants() {
        let mut hub = hub();
        let (tx_a, mut rx_a) = mpsc::channel(16);
        let (tx_b, mut rx_b) = mpsc::channel(16);
        let a = hub.join("node-a".into(), tx_a).unwrap();
        let b = hub.join("node-b".into(), tx_b).unwrap();
        hub.handle(a, Msg::Register { ids: vec![RDV.into()] });
        assert_eq!(drain(&mut rx_a), vec![Msg::Registered { online: vec![] }]);
        hub.handle(a, Msg::Signal { rdv: RDV.into(), side: 0, sid: SID.into(), body: "x".into() });
        assert_eq!(drain(&mut rx_a), vec![Msg::Undeliverable { rdv: RDV.into(), sid: SID.into() }]);
        hub.handle(b, Msg::Register { ids: vec![RDV.into()] });
        assert_eq!(drain(&mut rx_b), vec![Msg::Registered { online: vec![RDV.into()] }]);
        assert_eq!(drain(&mut rx_a), vec![Msg::Presence { rdv: RDV.into(), online: true }]);
        hub.handle(a, Msg::Signal { rdv: RDV.into(), side: 0, sid: SID.into(), body: "x".into() });
        assert_eq!(drain(&mut rx_b), vec![Msg::Signal { rdv: RDV.into(), side: 0, sid: SID.into(), body: "x".into() }]);
        // Rate limit: 2 a minute in this config.
        hub.handle(a, Msg::Signal { rdv: RDV.into(), side: 0, sid: SID.into(), body: "x".into() });
        hub.handle(a, Msg::Signal { rdv: RDV.into(), side: 0, sid: SID.into(), body: "x".into() });
        assert!(matches!(drain(&mut rx_a).last(), Some(Msg::Error { code, .. }) if code == "rate_limited"));
        drain(&mut rx_b);
        // Relay: lowest rtt plus penalty; the claim gets the same relay with its own side.
        let rtts = BTreeMap::from([("bom".to_string(), 100), ("sin".to_string(), 50)]);
        hub.handle(a, Msg::RelayRequest { rdv: RDV.into(), sid: SID.into(), side: 0, rtts: Some(rtts), need: None, est_bytes: None, exclude: None });
        let Some(Msg::RelayGrantMsg { relay, .. }) = drain(&mut rx_a).pop() else { panic!() };
        assert_eq!(relay.id, "sin");
        assert!(relay.username.ends_with(":BBBBBBBB.0"));
        hub.handle(b, Msg::RelayClaim { rdv: RDV.into(), sid: SID.into(), side: 1 });
        let Some(Msg::RelayGrantMsg { relay, .. }) = drain(&mut rx_b).pop() else { panic!() };
        assert_eq!(relay.id, "sin");
        assert!(relay.username.ends_with(":BBBBBBBB.1"));
        // A node that does not hold the rendezvous ID gets nothing.
        let (tx_c, mut rx_c) = mpsc::channel(16);
        let c = hub.join("node-c".into(), tx_c).unwrap();
        hub.handle(c, Msg::RelayClaim { rdv: RDV.into(), sid: SID.into(), side: 1 });
        assert!(matches!(drain(&mut rx_c).pop(), Some(Msg::Error { code, .. }) if code == "bad_request"));
        // Leaving tells the other side.
        hub.leave(b);
        assert_eq!(drain(&mut rx_a), vec![Msg::Presence { rdv: RDV.into(), online: false }]);
    }

    #[test]
    fn warm_grants_and_reclaim() {
        let mut hub = hub();
        let (tx, mut rx) = mpsc::channel(16);
        let a = hub.join("node-a".into(), tx).unwrap();
        // No rendezvous ID needed: the grant is the node's own.
        let rtts = BTreeMap::from([("bom".to_string(), 100), ("sin".to_string(), 50)]);
        hub.handle(a, Msg::RelayWarm { request: WarmRequest { rtts: Some(rtts), ..Default::default() } });
        let Some(Msg::RelayGrantMsg { sid, relay }) = drain(&mut rx).pop() else { panic!() };
        assert_eq!((sid.as_str(), relay.id.as_str()), (rdv::WARM_SID, "sin"));
        assert!(relay.username.contains(":w."));
        assert_eq!(relay.credential, rdv::turn_rest_credential(b"s2", &relay.username));
        // The same node gets its earlier username's credential back, and a new grant.
        let reclaim = rdv::Reclaim { relay: "sin".into(), username: relay.username.clone() };
        hub.handle(a, Msg::RelayWarm { request: WarmRequest { reclaim: Some(reclaim.clone()), ..Default::default() } });
        let got = drain(&mut rx);
        assert!(matches!(&got[0], Msg::RelayGrantMsg { sid, relay: r } if sid == rdv::RECLAIM_SID && r.username == relay.username && r.credential == relay.credential));
        assert!(matches!(&got[1], Msg::RelayGrantMsg { sid, .. } if sid == rdv::WARM_SID));
        // Another node never does.
        let (tx_b, mut rx_b) = mpsc::channel(16);
        let b = hub.join("node-b".into(), tx_b).unwrap();
        hub.handle(b, Msg::RelayWarm { request: WarmRequest { reclaim: Some(reclaim), ..Default::default() } });
        let got = drain(&mut rx_b);
        assert_eq!(got.len(), 1);
        assert!(matches!(&got[0], Msg::RelayGrantMsg { sid, .. } if sid == rdv::WARM_SID));
        // Session usernames are never reclaimable.
        let session = rdv::turn_rest_credentials(b"s2", unix_ms() / 1_000 + 60, SID, 0).0;
        hub.handle(a, Msg::RelayWarm { request: WarmRequest { reclaim: Some(rdv::Reclaim { relay: "sin".into(), username: session }), ..Default::default() } });
        assert_eq!(drain(&mut rx).len(), 1);
        assert_eq!(hub.relay_infos().len(), 2);
    }

    #[test]
    fn one_connection_cannot_hold_the_lock() {
        // Security review 1.0, C2: every message swept every pending grant under the one lock, with no limit.
        let mut hub = hub();
        let (tx, mut rx) = mpsc::channel(1_024);
        let a = hub.join("a".into(), tx).unwrap();
        for _ in 0..600 {
            assert_eq!(hub.handle(a, Msg::RelayRelease { sid: SID.into() }), Outcome::Continue);
        }
        assert_eq!(hub.handle(a, Msg::RelayRelease { sid: SID.into() }), Outcome::Continue);
        assert!(matches!(drain(&mut rx).last(), Some(Msg::Error { code, .. }) if code == "rate_limited"));
        let mut outcome = Outcome::Continue;
        for _ in 0..600 {
            outcome = hub.handle(a, Msg::RelayRelease { sid: SID.into() });
        }
        assert_eq!(outcome, Outcome::Close, "a client that keeps going past twice the limit is closed");
        assert_eq!(hub.counters.messages_dropped, 601);
    }

    #[test]
    fn quiet_nodes_and_expired_grants_are_forgotten() {
        let mut hub = hub();
        for i in 0..50 {
            let (tx, _rx) = mpsc::channel(16);
            let id = hub.join(format!("n{i}"), tx).unwrap();
            hub.handle(id, Msg::Register { ids: vec![RDV.into()] });
            hub.handle(id, Msg::RelayWarm { request: WarmRequest::default() });
            hub.leave(id);
        }
        assert_eq!(hub.grants_per_node.len(), 50);
        hub.sweep(Instant::now() + Duration::from_secs(3_601));
        assert!(hub.grants_per_node.is_empty());
        // Pending grants expire with their lifetime; a full table makes room by dropping the oldest instead of
        // refusing grants (review of PR #67: fresh keys from a few addresses could fill it for everyone).
        let mut hub = Hub::new(
            Config::parse("[server]\nlisten='x'\n[limits]\nmax_pending=2\npending_per_ip=2\n[[relays]]\nid='bom'\nkind='coturn'\nurls=['turn:a:3478']\nsecret_env='A'\n").unwrap(),
            HashMap::from([("bom".to_string(), b"s1".to_vec())]),
        );
        let request = |hub: &mut Hub, id: ConnId, sid: &str| {
            hub.handle(id, Msg::RelayRequest { rdv: RDV.into(), sid: sid.into(), side: 0, rtts: None, need: None, est_bytes: None, exclude: None });
        };
        let (tx, mut rx) = mpsc::channel(16);
        let a = hub.join("a".into(), tx).unwrap();
        hub.handle(a, Msg::Register { ids: vec![RDV.into()] });
        drain(&mut rx);
        for sid in ["AAAAAAAAAAAAAAAAAAAAAA", "BBBBBBBBBBBBBBBBBBBBBB", "CCCCCCCCCCCCCCCCCCCCCC"] {
            request(&mut hub, a, sid);
            assert!(matches!(drain(&mut rx).pop(), Some(Msg::RelayGrantMsg { .. })), "every grant is given");
        }
        assert_eq!(hub.pending.len(), 2);
        assert!(!hub.pending.contains_key(&(RDV.to_string(), "AAAAAAAAAAAAAAAAAAAAAA".to_string())), "the oldest made room");
        assert_eq!(hub.counters.pending_evicted, 1);
        hub.sweep(Instant::now() + Duration::from_secs(7_201));
        assert!(hub.pending.is_empty() && hub.pending_order.is_empty());
        // One address group gets its share; past it grants are still given, just not remembered.
        let ip: IpAddr = "203.0.113.5".parse().unwrap();
        let (tx, mut rx) = mpsc::channel(16);
        let b = hub.join_with("b".into(), tx, Some(ip)).unwrap();
        hub.handle(b, Msg::Register { ids: vec![RDV.into()] });
        drain(&mut rx);
        for sid in ["DDDDDDDDDDDDDDDDDDDDDD", "EEEEEEEEEEEEEEEEEEEEEE", "FFFFFFFFFFFFFFFFFFFFFF"] {
            request(&mut hub, b, sid);
            assert!(matches!(drain(&mut rx).pop(), Some(Msg::RelayGrantMsg { .. })));
        }
        assert_eq!(hub.pending_per_group[&ip], 2);
        assert_eq!(hub.counters.pending_skipped, 1);
    }

    #[test]
    fn a_rendezvous_id_holds_a_pair_not_a_crowd() {
        let mut hub = hub();
        let mut held = 0;
        for i in 0..20 {
            let (tx, mut rx) = mpsc::channel(64);
            let id = hub.join(format!("n{i}"), tx).unwrap();
            hub.handle(id, Msg::Register { ids: vec![RDV.into()] });
            if drain(&mut rx).iter().any(|m| matches!(m, Msg::Error { code, .. } if code == "too_many_ids")) {
                assert!(!hub.holds(id, RDV));
            } else {
                held += 1;
            }
        }
        assert_eq!(held, 8);
        assert_eq!(hub.by_rdv[RDV].len(), 8);
    }

    #[test]
    fn socket_allowance() {
        let mut hub = hub();
        for _ in 0..3 {
            let (tx, _rx) = mpsc::channel(1);
            assert!(hub.join("n".into(), tx).is_some());
        }
        let (tx, _rx) = mpsc::channel(1);
        assert!(hub.join("n".into(), tx).is_none());
    }

    #[test]
    fn exclude_and_exhaust() {
        let mut hub = hub();
        let (tx, mut rx) = mpsc::channel(16);
        let a = hub.join("a".into(), tx).unwrap();
        hub.handle(a, Msg::Register { ids: vec![RDV.into()] });
        drain(&mut rx);
        hub.handle(a, Msg::RelayRequest { rdv: RDV.into(), sid: SID.into(), side: 0, rtts: None, need: None, est_bytes: None, exclude: Some(vec!["bom".into(), "sin".into()]) });
        assert!(matches!(drain(&mut rx).pop(), Some(Msg::RelayDenied { code, .. }) if code == "pool_exhausted"));
    }

    #[test]
    fn repeated_pending_refreshes_compact_order_queue() {
        let mut hub = hub();
        let start = Instant::now();
        let key = (RDV.to_string(), SID.to_string());
        for i in 0..1_200u64 {
            hub.remember_pending(key.clone(), "bom".into(), start + Duration::from_secs(i + 1), None);
        }
        assert_eq!(hub.pending.len(), 1);
        assert!(hub.pending_order.len() <= 2 * hub.pending.len() + 1_024);
    }

    #[test]
    fn bounded_windows_evict_oldest_and_limit_group_ephemeral_keys() {
        let now = Instant::now();
        let mut windows = BoundedWindows::new(Duration::from_secs(3_600), 3);
        for k in ["a", "b", "c", "d"] {
            assert!(windows.hit(k.to_string(), 1, now).is_ok());
        }
        assert_eq!(windows.len(), 3);
        assert!(!windows.entries.contains_key("a"));
        assert!(windows.entries.contains_key("d"));
        let config = Config::parse(
            "[server]\nlisten='x'\n[limits]\ngrants_per_hour=1\n[[relays]]\nid='bom'\nkind='coturn'\nurls=['turn:a:3478']\nsecret_env='A'\n",
        )
        .unwrap();
        let mut hub = Hub::new(config, HashMap::from([("bom".to_string(), b"s1".to_vec())]));
        let mut granted = 0;
        for i in 0..(GRANTS_PER_GROUP_FACTOR + 2) {
            let (tx, mut rx) = mpsc::channel(4);
            let ip: IpAddr = format!("2001:db8:1:2::{i}").parse().unwrap();
            let id = hub.join_with(format!("ephemeral-{i}"), tx, Some(ip)).unwrap();
            hub.handle(id, Msg::RelayWarm { request: WarmRequest::default() });
            if matches!(drain(&mut rx).pop(), Some(Msg::RelayGrantMsg { .. })) {
                granted += 1;
            }
        }
        assert_eq!(granted, GRANTS_PER_GROUP_FACTOR);
        assert_eq!(hub.grants_per_group.len(), 1);
    }

    #[test]
    fn denied_group_spam_does_not_insert_or_evict_grants_per_node() {
        let config = Config::parse(
            "[server]\nlisten='x'\n[limits]\ngrants_per_hour=1\n[[relays]]\nid='bom'\nkind='coturn'\nurls=['turn:a:3478']\nsecret_env='A'\n",
        )
        .unwrap();
        let mut hub = Hub::new(config, HashMap::from([("bom".to_string(), b"s1".to_vec())]));
        hub.grants_per_node = BoundedWindows::new(Duration::from_secs(3_600), 2);
        let legit_ip: IpAddr = "198.51.100.1".parse().unwrap();
        let (legit_tx, mut legit_rx) = mpsc::channel(4);
        let legit = hub.join_with("legit".into(), legit_tx, Some(legit_ip)).unwrap();
        hub.handle(legit, Msg::RelayWarm { request: WarmRequest::default() });
        assert!(matches!(drain(&mut legit_rx).pop(), Some(Msg::RelayGrantMsg { .. })));

        let spam_group: IpAddr = "2001:db8:cafe:1::".parse().unwrap();
        let now = Instant::now();
        let group_limit = hub.config.limits.grants_per_hour.saturating_mul(GRANTS_PER_GROUP_FACTOR);
        for _ in 0..group_limit {
            assert!(hub.grants_per_group.hit(spam_group, group_limit, now).is_ok());
        }
        for i in 0..10 {
            let (tx, mut rx) = mpsc::channel(4);
            let ip: IpAddr = format!("2001:db8:cafe:1::{i}").parse().unwrap();
            let id = hub.join_with(format!("spam-{i}"), tx, Some(ip)).unwrap();
            assert!(hub.allow_grant(id, SID, now).is_none());
            assert!(matches!(drain(&mut rx).pop(), Some(Msg::RelayDenied { code, .. }) if code == "rate_limited"));
            assert!(!hub.grants_per_node.entries.contains_key(&format!("spam-{i}")));
        }
        assert_eq!(hub.grants_per_node.len(), 1);
        assert!(hub.grants_per_node.entries.contains_key("legit"));
    }

    #[test]
    fn bounded_windows_prefers_evicting_unsaturated_and_handles_zero_limit() {
        let now = Instant::now();
        let mut windows = BoundedWindows::new(Duration::from_secs(3_600), 3);
        assert!(windows.hit("zero".to_string(), 0, now).is_err());
        assert!(windows.is_empty());
        // "a" and "c" are saturated (count == limit); "b" is still below limit.
        assert!(windows.hit("a".to_string(), 2, now).is_ok());
        assert!(windows.hit("a".to_string(), 2, now).is_ok());
        assert!(windows.hit("b".to_string(), 2, now).is_ok());
        assert!(windows.hit("c".to_string(), 2, now).is_ok());
        assert!(windows.hit("c".to_string(), 2, now).is_ok());
        assert!(windows.hit("d".to_string(), 2, now).is_ok());
        assert_eq!(windows.len(), 3);
        assert!(windows.entries.contains_key("a"), "saturated entry must not be evicted before unsaturated");
        assert!(!windows.entries.contains_key("b"), "oldest unsaturated entry should be evicted first");
        assert!(windows.entries.contains_key("c"));
        assert!(windows.entries.contains_key("d"));
        // Expired entries are pruned before any live eviction.
        assert!(windows.hit("e".to_string(), 2, now + Duration::from_secs(3_601)).is_ok());
        assert_eq!(windows.len(), 1);
        assert!(windows.entries.contains_key("e"));
    }

    #[test]
    fn ipv6_slash_48_prefix_caps_grants_across_slash_64s() {
        let config = Config::parse(
            "[server]\nlisten='x'\n[limits]\ngrants_per_hour=1\n[[relays]]\nid='bom'\nkind='coturn'\nurls=['turn:a:3478']\nsecret_env='A'\n",
        )
        .unwrap();
        let mut hub = Hub::new(config, HashMap::from([("bom".to_string(), b"s1".to_vec())]));
        let mut granted = 0;
        for i in 0..(GRANTS_PER_V6_PREFIX_FACTOR + 5) {
            let (tx, mut rx) = mpsc::channel(4);
            let ip: IpAddr = format!("2001:db8:aaaa:{i:x}::1").parse().unwrap();
            let id = hub.join_with(format!("v6-{i}"), tx, Some(ip)).unwrap();
            hub.handle(id, Msg::RelayWarm { request: WarmRequest::default() });
            if matches!(drain(&mut rx).pop(), Some(Msg::RelayGrantMsg { .. })) {
                granted += 1;
            }
        }
        assert_eq!(granted, GRANTS_PER_V6_PREFIX_FACTOR);
        assert_eq!(hub.grants_per_prefix.len(), 1);
        // Once the /48 is capped, additional /64s do not insert into grants_per_node or grants_per_group.
        assert_eq!(hub.grants_per_node.len(), GRANTS_PER_V6_PREFIX_FACTOR as usize);
        assert_eq!(hub.grants_per_group.len(), GRANTS_PER_V6_PREFIX_FACTOR as usize);
        // IPv4-mapped addresses are not aggregated into IPv6 /48.
        assert_eq!(ipv6_prefix_48("::ffff:192.0.2.1".parse().unwrap()), None);
    }
}
