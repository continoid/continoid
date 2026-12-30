# Architecture

Continoid has two native clients. Each owns its UI, permissions, stored data and session
coordinator. The clients share a [wire contract](../protocol/messages.json), [test vectors](../protocol/test-vectors/)
and Rust code for Connect anywhere. A phone and Mac can pair on the local network or over USB
without a server.

## Where to start

| Area | Android | macOS |
| --- | --- | --- |
| Startup and service wiring | [ContinoidApplication.kt](../android/app/src/main/java/dev/continoid/android/ContinoidApplication.kt) | [ContinoidLauncher.swift](../macos/Sources/ContinoidMac/ContinoidLauncher.swift) calls [ContinoidApp.swift](../macos/Sources/ContinoidMac/ContinoidApp.swift) for a normal launch |
| User interface | [MainActivity.kt](../android/app/src/main/java/dev/continoid/android/MainActivity.kt) and [Compose screens](../android/app/src/main/java/dev/continoid/android/ui/) | [StreamPanel.swift](../macos/Sources/ContinoidMac/StreamPanel.swift) and [SettingsWindow.swift](../macos/Sources/ContinoidMac/SettingsWindow.swift) |
| LAN discovery | [NsdDiscoveryService.kt](../android/core/discovery/src/main/java/dev/continoid/core/discovery/NsdDiscoveryService.kt) | [Discovery.swift](../macos/Sources/ContinoidMac/Discovery.swift) |
| Pairing and message dispatch | [PairingCoordinator.kt](../android/app/src/main/java/dev/continoid/android/PairingCoordinator.kt) | [Pairing.swift](../macos/Sources/ContinoidMac/Pairing.swift) |
| Session admission and replacement | [SessionRegistry.kt](../android/app/src/main/java/dev/continoid/android/SessionRegistry.kt) | [SessionRegistry.swift](../macos/Sources/ContinoidMac/SessionRegistry.swift) |
| Feature policy and preferences | [ContinoidSettings.kt](../android/app/src/main/java/dev/continoid/android/ContinoidSettings.kt) | [ContinoidSettings.swift](../macos/Sources/ContinoidMac/ContinoidSettings.swift) |
| Tests | [App](../android/app/src/test/java/dev/continoid/android/) and [discovery](../android/core/discovery/src/test/) | [ContinoidMacTests](../macos/Tests/ContinoidMacTests/) |

## Connection lifecycle

1. **Find a route.** Android NSD and macOS Bonjour publish and browse `_continoid._tcp`.
   Advertised names, addresses and device IDs are hints. Both clients can retry known addresses
   after a connection drops. See [reconnect reliability](reconnect-reliability.md).
2. **Establish trust.** The session coordinator handles the invitation, code comparison and
   confirmation. A reconnect checks the saved peer identity. For storage, see
   `AndroidTrustRegistry` in the Android coordinator and
   [MacTrustRegistry.swift](../macos/Sources/ContinoidMac/MacTrustRegistry.swift).
   [SECURITY.md](../SECURITY.md) describes the trust boundaries and failure cases.
3. **Admit a session.** Both sides may dial at once. Each registry resolves competing connections
   for a given peer. When changing how a feature handles disconnection, test the case where a
   replacement session is already live.
4. **Exchange feature state.** Each peer sends `features.update` after authentication and when
   policy changes. A global disable takes precedence over a per-device setting. Check local
   policy at the point of use, including on receipt of a request. In the development build,
   Find device and Ping advertise permission to receive a sound. Check the destination's flag
   when sending. A sender can decline incoming sounds and still ring an eligible peer.
5. **Dispatch messages.** The coordinator's `receive` method routes each `kind` to a handler.
   Keep feature-specific validation, transfer state and UI work in their own types so they can
   be tested without opening a connection.

### Transports

The local network session exchanges newline-delimited JSON over TCP. Feature payloads use
application-layer encryption. Negotiated fast transfers can also use binary frames.
The [frozen v1 contract](protocol-v1.md) defines compatibility. The WebSocket envelope and
`core.hello` sections of [protocol.md](protocol.md) describe a proposed design.

- [USB](protocol.md#usb-transport-android-open-accessory) carries the same session through
  Android Open Accessory bridges. Start with [AoaAccessoryTransport.kt](../android/app/src/main/java/dev/continoid/android/usb/AoaAccessoryTransport.kt)
  and [AoaHost.swift](../macos/Sources/ContinoidMac/AoaHost.swift).
- [Connect anywhere](connect-anywhere.md) uses [rust/core](../rust/core/) for route selection
  and QUIC tunnels. The platform adapters are [ConnectAnywhere.kt](../android/app/src/main/java/dev/continoid/android/connect/ConnectAnywhere.kt)
  and [ConnectCore.swift](../macos/Sources/ContinoidMac/ConnectCore.swift).
  [rust/proto](../rust/proto/) contains shared protocol types and tests.
  [rust/rendezvous](../rust/rendezvous/) and [server/](../server/) support optional
  [self-hosted services](connect-anywhere-deploy.md).

## Feature entry points

| Feature | Where to look |
| --- | --- |
| Browser links | The [extension](browser-extensions.md) sends requests to the [native messaging host](../rust/browser-host/), which reaches [BrowserSupport.swift](../macos/Sources/ContinoidMac/BrowserSupport.swift) over a local socket. |
| File transfers | Start with the [phone share flow](phone-share-flow.md), [folder transfers](folders-and-settings-sync.md) and [resume rules](file-resume.md). |
| Notifications | [ContinoidNotificationListenerService.kt](../android/app/src/main/java/dev/continoid/android/ContinoidNotificationListenerService.kt) handles Android events. [Routing](smart-device-routing.md) determines which Mac alerts the user. |
| Verification codes | Android [selects notification text](../android/app/src/main/java/dev/continoid/android/codes/) for eligible recipients. The Mac [validates candidates](../macos/Sources/ContinoidMac/CodeReader.swift) and uses [local rules](../macos/Sources/ContinoidMac/AppleCodeRules.swift) on the Apple Intelligence path. [Local app access](local-agent-codes.md) is separate. |
| Calls and messages | Check the [permission and data handling rules](sms-call-policy.md) and [call media behaviour](call-media.md) before changing actions or prompts. |
| Screen sharing | See the [screen sharing flows](screen-sharing.md) and the [shared control contract](screen-control-core.md). |

## Trace a clipboard offer

To follow a file copied on Android through to the Mac, search for `clipboard.offer` in
[the message registry](../protocol/messages.json). The entry names its feature key,
direction, size limit and replay rule.

1. On Android, `PairingCoordinator.sendClip` selects a session. For an offer, follow
   `sendClipOffer` and `SessionClipLink`. [ClipboardOutbox.kt](../android/app/src/main/java/dev/continoid/android/ClipboardOutbox.kt)
   keeps the source available for a push or a later fetch.
2. On the Mac, find `receiveClipboardOffer` in `Pairing.swift`. It checks the active session
   and local feature policy, then decodes the payload with [ClipboardOffer.swift](../macos/Sources/ContinoidMac/ClipboardOffer.swift).
   [ClipboardInbox.swift](../macos/Sources/ContinoidMac/ClipboardInbox.swift) takes the accepted offer.
3. For a change to the offer format, start with [ClipboardOfferTest.kt](../android/app/src/test/java/dev/continoid/android/ClipboardOfferTest.kt)
   and [ClipboardOfferTests.swift](../macos/Tests/ContinoidMacTests/ClipboardOfferTests.swift).
   Follow the [compatibility rules](protocol-contract.md#compatibility-rules) and run the
   [shared and native checks](../CONTRIBUTING.md#running-the-checks).

## Settings on the Mac

[LiveSettingsView](../macos/Sources/ContinoidMac/LiveSettingsView.swift) observes app services
and supplies [SettingsModel and SettingsActions](../macos/Sources/ContinoidMac/SettingsModel.swift).
Screenshots and tests can supply sample state and actions directly.

The view files group [paired devices](../macos/Sources/ContinoidMac/SettingsDeviceViews.swift),
[feature settings](../macos/Sources/ContinoidMac/SettingsFeatureViews.swift) and
[app and privacy settings](../macos/Sources/ContinoidMac/SettingsAppViews.swift).
Use the [screenshot command](../CONTRIBUTING.md#native-apps) to inspect the result locally.

- For a new control, start with [SettingsControls](../macos/Sources/ContinoidMac/SettingsControls.swift)
  and the relevant feature view. [SettingsGroupViews](../macos/Sources/ContinoidMac/SettingsGroupViews.swift)
  assembles the cards.
- For navigation, update [card IDs and groups](../macos/Sources/ContinoidMac/SettingsCards.swift)
  and [search entries](../macos/Sources/ContinoidMac/SettingsSearchRegistry.swift). Keep existing
  pane IDs working for notifications and setup links.
- For a stored preference, check [migration requirements](upgrade-policy.md) and whether it
  belongs in [settings sync](folders-and-settings-sync.md).

## Platform lifecycle

Android uses a visible foreground service only while the user has enabled a
persistent connection. It listens to connectivity changes and respects Doze.
macOS uses a menu-bar app and listens for network and wake events.

Android Back navigation closes only the activity UI and intentionally leaves
the enabled connection service running. `Turn off Continoid`, available on the
Devices tab and in General settings, stops discovery and transport, removes the notification, and persists the
disabled state. Launching the main-profile app explicitly enables it again.
Android requires the running foreground service to post a notification. On phones
that allow dismissal, swiping it away keeps the connection running. General
settings also links directly to the Android connection notification channel.

Android activates networking only for the system user. Samsung
Secure Folder and managed-profile copies have isolated app storage and would
otherwise publish different device identities from the same physical phone.
Those copies show an explanatory screen and do not start discovery or the
foreground connection service.
