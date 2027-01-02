# Changelog

## 1.0.7

- Local discovery uses rotating aliases and generic names. Paired devices recognize each other using their saved identities.
- Updated Android and Mac clients encrypt whole frames after exchanging keys, including message types and file transfer headers.
- Added optional Bluetooth LE pairing for Android 12 and later. Start it on the Mac and choose **Pair over Bluetooth LE** in Add device on the phone. A local network or USB connection takes priority.

- Improved Mac playback controls on Android. Music and Spotify changes appear sooner, short gaps in metadata no longer clear the controls immediately, and expired playback information clears when a Mac stops sending updates. The Pause button uses an explicit pause command when available.
- The Mac rechecks the local network when a file or folder transfer finishes or is cancelled. Opening the menu also checks an idle Wi-Fi connection that missed a heartbeat.
- Improved on-device code reading for bank messages, formatted digits and mail previews. A compatible phone can send the matching expanded text of a shortened, visible SMS to the Mac's code reader. Two different clearly labelled active codes leave the alert plain.
- Tightened checks on Mac pairing files, queued sends, code model storage, local sockets and interrupted transfers. Resetting Activity and logs removes saved partial files from accessible receive folders and queued offline sends. The Mac verifies the downloaded code model again before loading it.
- Isolated Mac test controls in the user's temporary directory and checked direct connection addresses against their declared network type, including saved addresses and deprecated/special-use IP ranges.
- Added an optional verified Android link in the Mac QR pairing window (**Open Continoid directly on Android**) and a configurable **Keyboard shortcut** for Ping on the Mac.
- Fixed rendezvous registration stalling after transient ID changes, TURN allocation leak and release races, Android 14+ USB permission request crashes, paged contact splits/stalls, SMS lookup tracking cleanup, Mac folder waiting-send ordering, browser extension popup state labels and `mailto:` query/fragment checks, SARIF driver rule lookups and `null` handling, and release-note heading and checksum symlink checks.
- Split the Mac settings views from live app state. Added [shared local and CI checks](CONTRIBUTING.md#running-the-checks) for Rust, protocol, browser and release tooling, expanded dependency monitoring to Cargo and pip, and made Mac screenshot output opt-in.
- Added offline file sending with a 24-hour expiry, named destinations, restart recovery and cancellation. The Mac checks nested files before dispatch and while sending. Android preserves filename extensions when staging long names.
- Added conversation drafts, explicit retry confirmation for unconfirmed messages, paged phone contacts and a default Calls tab.
- Added an Android action to send the latest accessible screen capture to the named Mac. The permission prompt now returns to the capture action, and the clipboard action sends only the copied item.
- Made Find device and Ping permissions independent on each receiving device. Clarified per-device grants, Focus and Do Not Disturb setup, playback direction and player selection.
- Updated Mac settings and transfer windows with native controls, keyboard navigation and support for increased contrast and reduced transparency. Extended Unlock to reveal to clipboard history.
- Improved notification and SMS handling and local recognition of clearly labelled codes. [Local app access](docs/local-agent-codes.md) requires a new opt-in after upgrading from sender filters and covers all senders for up to ten minutes.
- Kept pending browser links out of persistent storage and simplified browser connector setup.
- Named devices in the Mac update notice, clarified when Continoid restarts and tightened its local update socket.
- Bounded transport queues and signalling payloads, improved reconnects and validated relay configuration. Relay redeployment now requires an explicit option.
- Added release version and notes checks, Android package and signer verification, and stricter checks on release checksums.

## 1.0.6

- Fixed Android not reconnecting to a Mac reached over Tailscale after it was paired by address or set as a trusted device: tailnet addresses are now dialled through the active tailnet VPN, including on mobile data. Reconnects also retry when network access returns.
- Improved on-device verification code model availability and clipboard reliability on macOS.
- Hardened Android updater cancellation, clipboard log reading, and folder journal cleanup during storage recovery.
- Fixed macOS share extension queuing, USB close races, global hotkeys, and browser helper socket setup.
- Used alarms to clear the browser extension badge and preserved the popup user gesture.
- Hardened rendezvous URL checks, TURN handling, FFI, and hub compaction in the Connect anywhere core.
- Added coturn STUN health checks to relay compose files and applied `auto_updates` to all Macs in the Homebrew cask.
- Updated Android Gradle Plugin (`com.android.application` and `com.android.library`) to `9.5.3` and added concurrency cancellation to CI workflows.

## 1.0.5

- Added USB pairing and connections through Android Open Accessory, with automatic preference for a cable, Wi-Fi fallback and no USB debugging requirement.
- Added screen-sharing and extended-display handoff during brief USB and Wi-Fi route changes. Active file transfers defer switching onto USB.
- Added 32-bit ARM (`armeabi-v7a`) support alongside ARM64 and x86_64 in Android APKs, including the native transfer and Connect anywhere libraries.
- Simplified setup and settings across both apps, consistently referring to Android phones and tablets as devices where appropriate.
- Retired the Nightly update channel, migrating existing selections to Beta. Removed Obtainium setup links in favor of built-in updates.

## 1.0.4

- Added **Extend display** on Android tablets, with a native extended Mac desktop, landscape and portrait connections, full-screen viewing, and automatic display removal on stop or disconnect. Existing Mac input works across displays, and touch control uses the existing remote-control grant.
- Improved Android Do Not Disturb, Silent, and Vibrate status synchronization, including changes made on the phone and read-only Focus status on the Mac.
- Made the Android clipboard change watcher use the system logcat executable explicitly.
- Added separate Apple silicon and Intel macOS packages, per-architecture Sparkle feeds, architecture verification, and Homebrew cask updates for both architectures.

## 1.0.3

- Restored the optional on-device code model download on macOS and added release checks for its manifest, model and licence files.
- Android lists installed apps in notification settings, so forwarding can be disabled before an app sends its first notification.

## 1.0.2

- Improved incoming call routing so an idle or sole available Mac can receive calls when appropriate.
- Simplified call controls and made recent calls easier to refresh and browse, including repeat calls to the same number.
- Made the Android connection notification dismissible on supported devices, added a notification settings shortcut, and added a power button on the Devices tab.
- Improved automatic updates across all channels, including faster checks and retries after failed checks.
- Preserved the Android pairing identity when restoring a missing device ID preference.
- Improved macOS notification banners for automatically copied verification codes.

## 1.0.1

- Unified settings categories and simplified setup across Android and macOS, with clearer per-device permissions.
- Made the Android clipboard controls in the connection notification optional and off by default, and clarified Tailscale and Continoid connection options.
- Simplified Calls, Mac actions, remote control and screen sharing by managing access on the device that provides the feature.
- Improved speaker controls during calls and feedback for failed or unconfirmed call actions.
- Improved the Android APK download QR flow on macOS.
- Fixed Android settings search so it scrolls to the selected control before highlighting it.
- Cleaned up release workflows, Homebrew Cask packaging, and repository configuration for public `continoid` GitHub releases.

## 1.0 (1.0.0)

- **Clipboard:** Automatic Mac-to-phone clipboard sync, one-tap and foreground phone-to-Mac sync, plus images, files, and long text (`clipboard_files_draft1`).
- **Notifications & codes:** Mirrored phone notifications with inline reply and actions, quiet delivery on inactive Macs, and local one-time code extraction from SMS and supported mail apps.
- **Calls & texts:** Incoming call card, Calls window with dialer, contacts search, SIM selection, media pause/mute during calls, and SMS conversations on macOS.
- **Files & browsing:** Resumable file and folder transfers in both directions, Phone files browser with thumbnails, Quick Look, and Send/Tray integration.
- **Remote control & screen sharing:** Phone touchpad/keyboard/slides remote for Mac, bidirectional screen viewing and unattended control with visible active indicators and instant Stop.
- **Browser extension:** Manifest V3 extension and native messaging helper for Chrome, Edge, Firefox, Brave, and Arc.
- **Connect away from home:** Tailscale pairing and optional self-hosted rendezvous + TURN relay support (`rust/core`, `server/`).
- **Privacy & settings:** Touch ID / Mac password privacy lock, local activity stream, grouped settings with search, and English/Russian localizations.
