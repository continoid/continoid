# Security and privacy review, 1.0

What was checked in Continoid for 1.0: Connect anywhere (core, control service and self-hosted relays),
LAN first, file resume, fast transfers and the speed test, the Transfers window, screen sharing both ways
and phone control, browser extensions, local agent codes, and the updaters. Accessibility and localisation
are documented separately. This is an internal engineering review, not an outside audit.

Updates to the findings below include [unreleased work](../CHANGELOG.md#unreleased).
Local test results do not establish the status of a hosted deployment.

## Scope and method

The threat model is [SECURITY.md](../SECURITY.md): the network is hostile (it can watch, change, replay, race and
flood), a paired device may later be compromised, other local apps and other local users are not trusted, and the
operating system and its key store are. For Connect anywhere we added two parties: anyone on the internet can use the
control service and the relays (the app is open source), and the operator of the control service or a relay may be
curious.

Four reviewers each took one surface (Connect anywhere and LAN first; files, resume, and the Transfers
window; screen sharing and control; local IPC and updaters), threat-modelled it, read the code and wrote a
regression test for each suspected issue.

Severity:

- **Critical:** code execution or trust taken over at scale without pairing.
- **High:** someone who is not paired, a web page, another user or a local app gets code execution, data, trust or
  spend past the never-a-charge cap; or a paired device writes outside what it was given.
- **Medium:** a paired device gets more than it was granted, a resource attack that needs a restart, a meaningful
  privacy leak, or an update verification gap.
- **Low:** defence in depth.
- **Info:** noted, no change needed now.

Paths are relative to `android/app/src/main/java/dev/continoid/android/` (Android) and `macos/Sources/ContinoidMac/` (Mac)
unless they start at the repository root. IDs: C Connect anywhere, F files, S screen and control, I IPC and updaters.

## Summary

| | Found | Fixed | Open |
| --- | --- | --- | --- |
| Critical | 0 | 0 | 0 |
| High | 1 | 1 | 0 |
| Medium | 7 | 5 | 2 |
| Low | 21 | 14 (C5 in part) | 7 (C10 in part) |

Operational follow-ups are listed under [Operational follow-ups](#operational-follow-ups).

| ID | Severity | Surface | Finding | Status |
| --- | --- | --- | --- | --- |
| F1 | High | Mac | A link put where a kept partial waits was written through on resume | Fixed |
| C2 | Medium | Control service | One client could stall the service's single lock; memory grew without bound | Fixed, deploy pending |
| C3 | Medium | Core, apps | Dials to addresses learned on another network are not pinned (privacy) | Open, needs a wire change |
| C4 | Medium | Relays | coturn could relay to its own host's addresses | Fixed: host firewall rule on relay hosts |
| F3 | Medium | Android, Mac | Any paired device could start speed tests without limit | Fixed |
| S1 | Medium | Mac | The touchpad could press Allow on the screen prompt | Fixed |
| S2 | Medium | Mac, Android | A controlling device could raise its own grants in Settings | Fixed |
| I2 | Medium | Updaters | Update feeds are not signed (Mac) | Open, separate PR |
| C5 | Low | Core | Unauthenticated direct tunnels could crowd out ICE tunnels | Fixed (QUIC Retry open) |
| C6 | Low | Control service | `X-Real-IP` believed from any peer | Fixed, deploy pending |
| C7 | Low | Control service | `/v1/status` is public | Fixed 27 Nov: tailnet only at the edge; port 18450 was already unreachable from outside |
| C8 | Low | Relays | Relay logs kept without a limit | Fixed, deploy pending |
| C9 | Low | Core | Timing events carried IP addresses | Fixed |
| C10 | Low | Core, Mac | Learned address validation and restricted devices receiving a pair secret | Core validation fixed, restricted-device policy open |
| C11 | Low | Core, control service | Signalling replay after a session ends; TURN answers matched by ID only | Open |
| F4 | Low | Mac | No back-pressure from the main queue on fast chunk floods | Open |
| F5 | Low | Mac | Reset > Activity leaves resume records and kept partials | Fixed |
| F6 | Low | Session client | No free-space check for received files | Fixed |
| F7 | Low | Mac | Core library path from the environment in release builds | Fixed |
| F8 | Low | Mac | Debug test instance control folder in shared `/tmp` | Fixed |
| F9 | Low | Scripts | The stress script picked any adb device | Fixed |
| S3 | Low | Android | Phone control grants survived Reset > Everything | Fixed |
| S4 | Low | Mac | Lock state came only from notifications | Fixed |
| S5 | Low | Mac | An old input session or stream could be replayed once the memory rolled over | Fixed |
| S6 | Low | Android | Consent prompts can be raised again and again | Open |
| S7 | Low | Android, Mac | Prompts show the name the peer reports | Open |
| S8 | Low | Mac | Settings sync can turn Remote control back on globally | Open, decision |
| I6 | Low | Extensions | The Firefox add-on ID is not reserved | Open |
| I12 | Low | Mac | A restored code model is checked by size only | Fixed |

## High

### C2. One client could stall the control service; memory grew without bound

- **Where:** `rust/rendezvous/src/hub.rs:395` (every message swept every pending grant under the one lock), `:519`,
  `:599` (per-node grant windows never removed), `:546` (pending grants anyone can create, kept 2 h), `:397`, `:402`
  (register and release not rate limited), `:498-507` (a signal fans out to every connection on an ID).
- **Evidence:** a scratch test left 20,000 grant windows and 20,000 pending entries after 20,000 nodes had gone, and
  1,000 messages then held the lock for 1.75 s (debug build). The container has 256 MiB.
- **Fix:** 600 messages a minute per connection (then dropped; past twice that the connection closes); expired
  entries swept at most once a second, in expiry order; quiet nodes' windows forgotten; pending grants (only a
  convenience for the other side's claim) capped at 1,000 per address group and 100,000 in all, the oldest making
  room, so grants are never refused because the table is full; at most 8 connections on one rendezvous ID.
- **Tests:** `one_connection_cannot_hold_the_lock`, `quiet_nodes_and_expired_grants_are_forgotten`,
  `a_rendezvous_id_holds_a_pair_not_a_crowd`.

### C3. Dials to addresses learned on another network are not pinned (privacy), open

- **Where:** `rust/core/src/node.rs:773-800` (`dial_direct` without a certificate pin), `:666-677`, `:1957-1980`;
  `LanFirst.kt:168-189`, Mac `Pairing.swift:4861-4880`.
- **What:** a device away from home keeps dialling addresses it learned elsewhere, including private ones. The
  connection's identity is still proven by the inner handshake, so nothing more than the first message is exposed, but
  whoever answers at that address on the current network receives the reconnect offer, which names the devices. This
  contradicts [connect-anywhere.md](connect-anywhere.md#54-what-each-party-sees) 5.4 for an active party on the
  device's network.
- **Proposed fix (wire change, separate PR):** send the current certificate hash inside the session with
  `connect.addresses` and pin learned-address dials to it, or prove the pair secret before the first stream carries
  anything; dial a learned LAN address only on the network it was learned on (a keyed network tag); leave the device
  name out of reconnect offers.

### C4. Isolating other UDP services on relay hosts

- **Where:** `server/relay/turnserver.conf.template:25-36`, `entrypoint.sh:54-56`.
- **What:** the denied ranges covered private and special addresses but not the relay host's own public address, so
  a client with credentials could reach UDP services bound on that host. Confidence: likely; the hosts' listening
  ports were not checked from here.
- **Why not in coturn:** denying the relay's own address breaks two peers on the same relay, and the core asks
  permission for every relay in the pool, its own included; coturn has no exception for itself and refuses the whole
  request (review of PR #67).
- **Proposed fix (relay hosts, at the next redeploy):** a host firewall rule that drops UDP from the relay's own
  address and relay ports to anything but other relay ports, in
  [relay host firewall guide](connect-anywhere-deploy.md#relay-host-firewall). Check `ss -ulpn` on each host. The template
  now also denies 240.0.0.0/4.

### F3. Any paired device could start speed tests without limit (Android, Mac)

- **Where:** `SpeedTest.kt:494-509`, `:535-538`; Mac `SpeedTest.swift:485-505`, `:523-526`.
- **What:** the receiving side answered `ready` to every `speed.start` with no gate, so a compromised device could keep
  the other one sending at full speed, over mobile data or a relay too, and learn its screen and network state from
  each answer.
- **Fix:** a test another device starts needs Files on for it, at most one every 10 seconds and six an hour; a refusal
  carries nothing about this device's network.
- **Tests:** `SpeedTestIncomingTest` (Android), `SpeedTestIncomingTests` (Mac).

### S1. The touchpad could press Allow on the screen prompt (Mac)

- **Where:** `RemoteInputHost.swift:302-311` (a session ends, then held buttons are released), `MacScreenShare.swift:283`,
  `MacScreenConsentPanel.swift:18-25`.
- **What:** Allow was refused while a phone controlled the Mac, but the check ran when SwiftUI fired the action, on
  mouse-up. A phone with Remote control could hold the button down on Allow and end its session; the release Continoid
  injects as the session ends then arrived after the check had stopped applying. Confidence: likely; the timing was
  not run on a Mac.
- **Fix:** every event Continoid injects for another device carries a mark (`eventSourceUserData`), and Allow ignores
  marked clicks, whatever the session state.
- **Tests:** `testAnInjectedClickNeverPressesAllow` (`MacScreenShareTests`).

### S2. A controlling device could raise its own grants in Settings (Mac, Android)

- **Where:** Mac `MacScreenShare.swift:210-218`, `SettingsWindow.swift:2250-2277`, `ContinoidSettings.swift:503-506`;
  Android `ContinoidSettings.kt:383`, `:488-496`.
- **What:** a phone controlling a Mac could open Settings and set its own screen grant to Allow without asking, or turn
  on Remote control, Mac actions or Calls for itself or other phones. Android already refused raising phone control
  grants during control, but a controlling Mac could turn on browsing this phone, changing files here and starting
  updates, the switches that never sync so that only the person on the phone decides.
- **Fix:** while a device controls this one, those grants cannot be raised; lowering always works.
- **Tests:** `testAGrantCannotBeRaisedWhileAnythingControlsThisMac`, `testGrantsCannotBeRaisedWhileThisMacIsControlled`
  (Mac), `ControlledPhoneSettingsTest` (Android).

### I2. Update feeds are not signed (Mac), open

- **Where:** `macos/Resources/Info.plist:45-53`, `scripts/continoid/release_tools.py`.
- **What:** HTTPS stops a network attacker, and every installed build is signed. Signing the Sparkle feed itself (`SURequireSignedFeed`) provides defence-in-depth beyond per-ZIP EdDSA verification; Android checks the APK's own version code and signer.
- **Proposed fix:** sign the appcast and configure `SURequireSignedFeed` cleanly once feed signing keys are deployed.

## Low

### Fixed

| # | Finding | Fix | Test |
| --- | --- | --- | --- |
| C5 | 16 unauthenticated direct tunnels from the local network (or a global IPv6 address) refused every ICE tunnel too; sources counted per exact IPv6 address; handshakes not counted (`node.rs:1685-1693`) | ICE tunnels have their own allowance; IPv6 sources counted per /64; at most 32 handshakes | `incoming_tunnels_cannot_crowd_out_ice` |
| C6 | `X-Real-IP` taken from any peer, so a client reaching the published port directly chose its own address for the per-address limit (`main.rs:273-275`) | Believed only from loopback or private (proxy) peers | `real_ip_only_from_the_proxy` |
| C7 | Public status page exposed service usage | Tailnet only at the edge as of 27 Nov | See operational follow-ups for self-hosted sites |
| C8 | coturn session lines (client and peer addresses) kept in Docker's log without a limit | 10 MB, three files | Config |
| C9 | Dial and accept errors in timing events carried the peer's address, which the Mac logs as public (`node.rs:778-789`, `:1711-1715`) | Route kind and reason only | Code review |
| S5 | The Mac remembered 64 ended input sessions and 16 phone screen streams, so a recorded one could be replayed later in the same connection | 4,096 and 1,024 | `testAnEndedSessionStaysRefusedAfterManyMore` |
| F5 | Reset left interrupted file data behind | Activity and Everything clear recorded partials. Active receives keep their checkpoints during Activity reset. | `LocalDataResetTests` |
| F8 | Other accounts could prepare debug command files in shared temporary storage | Test controls and browser fixtures require private directories owned by the current user. | `TestInstanceSecurityTests` |
| I12 | Restored model bytes were trusted based on the record and file size | Verify the pinned SHA-256 on every cold load and pass the same file descriptor to the native loader. | `CodeModelTests` |

### Open

| # | Finding | Proposed fix |
| --- | --- | --- |
| C10 | The shared core now checks address kinds before scheduling direct dials (`peer_updates_keep_only_valid_dial_targets`). The Mac still gives restricted tailnet devices and agents a pair secret. | Decide whether restricted devices may connect from anywhere |
| C11 | Sealed signalling can be replayed by the operator after a session ends (refusal of service only); TURN answers matched by transaction ID only | Remember ended session IDs for 5 minutes; check the source and integrity of TURN answers |
| F4 | The Mac decrypts chunks off the main queue and queues writes without back-pressure | Read the next batch only when the main queue has drained, or cap queued bytes |
| S6 | A Mac can raise the phone's control prompt again and again; Allow has no tap delay; the capture dialog opens at once while Continoid is in front | Back off after a decline; ignore Allow for 600 ms; route requests through a card |
| S7 | Prompts and pills show the name the peer reports | Show the stored name of the pinned device |
| S8 | Settings sync can turn the global Remote control switch back on while per-device grants persist (documented; now refused while controlled) | Ask on this Mac before a remote turn-on of a grant-gated feature (decision) |
| I6 | The Firefox add-on ID `continoid@continoid.invalid` is not reserved on AMO | Reserve it with an unlisted upload when publishing to AMO |

### Info

- The control service limits grants per node, but a client creating multiple nodes can still consume coturn bandwidth.
- A warm relay username is per node and lasts 12 hours, so the relay can link one device's addresses over
  that time. QUIC Initial packets show `continoid` (SNI) and `continoid/1` (ALPN), so the traffic is recognisable.
- While the development build's [local code permission](local-agent-codes.md) is on, any
  process running as the current Mac user can read new codes from all senders for up to ten minutes.
  Upgrading from sender filters requires fresh consent.
- The phone shows the Mac's screen in an activity without `FLAG_SECURE`, so it can appear in Android's recents; the
  Mac's phone screen window is not excluded from screen capture. Product decision.
- The outer-only `files.resume.wait` has no message ID and can be repeated within a session (refusal of service
  only). Android kept partials expire only at start or the next claim; MediaStore's 7-day pending expiry is the
  backstop.

## Checked and found sound

- **Control service sign-in:** challenge signature, the single-flight sign-in bound to host, time and nonce, the
  nonce memory cap; signals and claims need the rendezvous ID registered, and IDs are 128-bit HMACs, so no node can
  act in another pair's name.
- **Sealed signalling:** associated data binds rendezvous ID, side and session; the side and the 5-minute window are
  checked; bodies bounded.
- **Tunnels:** protocol 2, trusted offer, no prompt, envelope tags on every frame, the core's peer must match the
  offer; the pin is stored before the answer goes out and no tunnel starts without one; Forget removes the pair secret,
  learned addresses and the core peer; the loopback bridge needs a one-time token compared in constant time. LAN first
  cannot move a session to an attacker: a new session must still authenticate.
- **Earlier Connect review fixes** (`b97d39b8`, `e078e804`) hold; so do the fast-transfer fixes (`204eef76`) and the
  mesh and codes fixes (`160562f6`, `d582a99d`, `36f8bfe8`, `395b66eb`, `8aed719f`).
- **File resume:** a partial is chosen by the authenticated device, size, hash and current receive folder, never a
  path from the peer; the receiver picks the offset and a prefix hash leaves only when it matches, so there is no hash
  oracle; record part names are validated; limits of 4, 16, 20 GiB and 24 hours on all three; Forget removes partials.
  The 0.10 fixes H2, M3, M5, M6 and M11 hold in the resume paths.
- **Binary frames** are capped before allocation on all three; replay across sessions fails (fresh key, associated
  data, message ID window).
- **Stress build and test hooks:** the stress build type has its own app ID and debug signing, its receiver exists
  only in `src/stress` behind `DUMP`, and nothing in release scripts or CI refers to it; release, play and qa manifests
  and ProGuard rules are clean; the `CONNECT_DEBUG` receiver needs `BuildConfig.DEBUG` and `DUMP`; Mac `TestInstance`
  and settings test hooks are compiled out of release builds.
- **Transfers window:** Reveal, Quick Look and Open act on local final paths, never on strings from the peer.
- **Android control:** the accessibility service is not exported, binds only through `BIND_ACCESSIBILITY_SERVICE` and
  reads no window content; the controlling Mac cannot answer the phone's prompt; input is bound to transport, stream,
  geometry and arrival nonce and rebuilt per packet; Control, Alt and Meta never reach the phone; text is capped.
- **Mac control:** Control, Option and Command are never posted from the touchpad; positions are fenced to the shared
  display; revoking a grant or locking ends things at once (0.10 L9 holds).
- **Browser helper:** 8 KiB limit before allocation, strict JSON, `javascript:`, credentials, bad ports and USSD
  refused; the Mac socket checks owner, mode and peer user; the extension checks `sender.id` and has no
  content scripts.
- **Updaters:** Android checks HTTPS, size, SHA-256, package, version code and signer before installing; Sparkle
  verifies EdDSA before extraction.

## Privacy summary

What each party can see after this branch, and what it keeps.

| Party | Sees | Keeps |
| --- | --- | --- |
| Control service (`connect.example.invalid`) | Node keys and addresses while connected, the app name and version, registered rendezvous IDs, relay round trips, size and timing of sealed signals, and relay grants | Connections, pending grants and counters in memory |
| Own relays (coturn) | Both devices' public addresses and ports, timing, volume, the TURN username; QUIC packets | Session lines in Docker's log, at most about 30 MB (C8) |


| GitHub | Update feed and download requests: address, version, channel, timing; model downloads | GitHub's own retention |
| Someone on the device's network | The same as a relay on relayed or direct paths. Open (C3): an active party at an address the device learned on another network | |
| Paired device | What the person granted it, as before; a speed test answer shows the other device's network type and screen state only once it is accepted | |
| This device | Transfer history (Mac, up to 2,000 entries over 30 days, 0600), resume records (file names, up to 16, 24 hours), kept partials in the receive folder (24 hours), grants bound to identity keys, logs without content | Reset and Forget remove them. Deleting a partial requires access to its receive folder. |

## After review

The review of this branch (PR #67) found two blockers and four should-fix items in the first fixes. What changed:

- **C4:** the first fix denied the relay's own addresses in coturn, which breaks two peers on the same relay and every
  pool permission request. Removed; the protection moves to a host firewall rule (open, at the next redeploy).
- **C2:** one global pending cap let a few addresses fill it for everyone. Now per address group, the oldest making
  room, and grants are never refused for it.
- **F1:** new parts no longer need this user's owner ID and a single link (a receive folder on a network volume can
  report another owner); `O_EXCL | O_NOFOLLOW` already proves a new part is ours. Kept parts keep the checks.
- **F3:** the Mac no longer counts a start it cannot answer. A refusal for the limit is still `busy`: the protocol has
  no other word, and older apps understand it.
- **Second review:** the core no longer drops still-valid warm credentials when a refresh fails (a phone asleep for
  10 minutes, or Wi-Fi to mobile): it tries them again and asks for others if the relay refuses them.
- Not done: feedback when a switch is refused while the device is controlled. It needs new copy in both apps and
  their translations, so it goes with the localisation review.

## Operational follow-ups

1. **Deploy the control service** (C2, C6) when running self-hosted Connect anywhere.
2. **Deploy relays** (C8) with the host firewall rule for C4 in
   the [relay host firewall guide](connect-anywhere-deploy.md#relay-host-firewall). Check `ss -ulpn` on each relay host.
3. **Restrict `/v1/status`** (C7) to private/admin access at the reverse proxy.
4. **Sign update feeds** (`SURequireSignedFeed`, I2) once feed signing keys are configured.
5. **Reserve the Firefox add-on ID** (I6) if publishing signed Firefox builds later.
6. **Pin learned addresses with certificate hashes** (C3) in a future protocol update.
7. **Product decisions:** whether restricted tailnet devices may connect from anywhere (C10), confirmation before a
   synced turn-on of Remote control (S8), and `FLAG_SECURE` for the Mac's screen on the phone (Info).

## Tests and where they ran

- **Rust:** `cargo test --workspace` on Linux and macOS CI.
- **Android:** `:app:lintDebug`, `:app:testDebugUnitTest`, `:core:discovery:testDebugUnitTest`.
- **Mac:** `swift test -Xswiftc -warnings-as-errors --skip MacTrustRegistryTests`.
- **Scripts:** `python3 -m unittest discover -s scripts/continoid/tests`, `sh -n`.
- Nothing was run against production servers in unit suites.
