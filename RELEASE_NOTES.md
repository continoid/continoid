# Continoid 1.0.7

Continoid connects an Android device and a Mac over Wi-Fi, USB, Tailscale or an optional self-hosted encrypted relay.

## What's new in 1.0.7

- **File transfers.** Choose **Send when back online** to wait up to 24 hours for a specific paired device. Cancel waiting sends in Transfers. The Mac checks for changes inside selected folders and keeps folder sends waiting when the peer does not support folders. Android keeps file extensions when shortening long names.
- **Pairing and shortcuts.** Turn on **Open Continoid directly on Android** in the Mac QR window to open Continoid directly on Android when installed (or fall back to the local pairing page in the browser). Set a **Keyboard shortcut** for Ping under **Settings > Device > Ping** on the Mac.
- **Messages and calls.** Keep editing a draft while your phone is offline. Check the phone before retrying a message marked **Send unconfirmed** to avoid sending it twice. Browse phone contacts without splitting multi-number contacts or stalling on oversized entries, and choose the default Calls tab.
- **Screen captures.** Use **Send last capture to** in the Android connection notification to send the latest accessible screenshot or recording to the named Mac. **Send copied item** sends the clipboard.
- **Device controls.** Decide which devices can ring or ping this one. Follow the setup steps for Focus and Do Not Disturb in either direction and choose which media player to control.
- **Mac privacy and accessibility.** Unlock to reveal also covers clipboard history. Settings and transfer windows adapt to the Mac's contrast and transparency preferences. Resetting Activity and logs removes saved partial files and queued offline sends, and Mac pairing, queue, socket and model file checks are tightened.
- **Verification codes.** The Mac can recognise clearly labelled codes locally and verifies the downloaded code model again before each cold load. A compatible phone can send the matching expanded text of a shortened, visible SMS to the Mac's code reader, and conflicting labelled codes leave the alert plain. If you previously allowed local apps to read codes using sender filters, access starts off again. Enabling it now lets any process running under your Mac account read new codes from all senders for up to ten minutes.
- **Browser sharing.** Connector setup opens the installation guide and reports launch problems. The updated extension keeps a pending link in memory for up to 30 seconds while you choose a device, fixes disabled-device labels on unsupported tabs and rejects control escapes in `mailto:` queries/fragments.
- **Reliability.** Fixed Android 14+ USB accessory permission requests, rendezvous registration stalls, TURN allocation leak and release races, SMS lookup tracking cleanup and direct-dial address validation. Improved rendezvous configuration validation, reconnects, transfer cancellation and notification cleanup.

## Install

- **macOS (Homebrew):**
  ```sh
  brew tap continoid/tap && brew trust --cask continoid/tap/continoid && brew install --cask continoid/tap/continoid
  ```
- **macOS (DMG):** Download `Continoid-<version>-macOS.dmg` for Apple silicon or `Continoid-<version>-macOS-x86_64.dmg` for Intel, drag `Continoid.app` to Applications, and allow it once in **System Settings → Privacy & Security** if Gatekeeper prompts.
- **Android (APK):** Download `Continoid-<version>-Android.apk` and open it to install.
- **Browser extension:** Install `Continoid-<version>-Chrome.zip`, `-Edge.zip`, or `-Firefox.zip` following [docs/browser-extensions.md](https://github.com/continoid/continoid/blob/main/docs/browser-extensions.md).
- Checksums (`SHA256SUMS`) and release metadata are attached to the release.

## Notes and limitations

- The macOS app is ad-hoc signed without an Apple Developer ID certificate. Using Homebrew removes the download quarantine attribute automatically; manual DMG installs require allowing the app once in **System Settings → Privacy & Security**.
- Most permissions and features (SMS, Calls, remote control, screen sharing) remain off until explicitly enabled in setup or Settings.
- Update both Android and macOS together. If a pairing stops reconnecting across major changes, forget and pair again.
- USB requires a data-capable cable, a compatible Android device that exposes its USB interface, and accessory permission when prompted. Screen-sharing handoff keeps the approved capture for up to 15 seconds. See the [USB guide](https://github.com/continoid/continoid/blob/main/docs/user-guide.md#connect-over-usb).
- Extended display uses macOS virtual-display technology and the existing Screen Recording permission. Tablet viewing requires no additional Android permissions.
- The optional on-device code model is downloaded separately under the Gemma Terms of Use; the app works without it.

## Licence and source

Continoid is free software licensed under `AGPL-3.0-only`. See [LICENSE](https://github.com/continoid/continoid/blob/main/LICENSE), [NOTICE](https://github.com/continoid/continoid/blob/main/NOTICE), and [TRADEMARK.md](https://github.com/continoid/continoid/blob/main/TRADEMARK.md). Source and issues: <https://github.com/continoid/continoid>.
