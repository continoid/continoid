# Continoid 1.0.7

Continoid connects an Android device and a Mac over Wi-Fi, USB, Tailscale or an optional self-hosted encrypted relay.

## What's new in 1.0.7

- **File transfers.** Choose a paired device and queue files for up to 24 hours when it is offline. Cancel waiting sends from Transfers. The Mac checks that the selected files have not changed before sending.
- **Messages and calls.** Keep drafts separate for each device and conversation, confirm retries when delivery is uncertain and browse phone contacts in the Calls window.
- **Screen captures.** The Android connection notification names the Mac that will receive your latest accessible screenshot or recording.
- **Device controls.** Check permissions by device, set up Focus and Do Not Disturb, and choose which media player to control.
- **Verification codes.** Clearly labeled codes can be recognized locally. Local apps need explicit permission to access new codes.
- **Browser sharing.** The connector setup opens its guide, and unsent links stay in memory only briefly while you choose a device.
- **Reliability.** Improved reconnects, transfer cancellation, notification cleanup and relay limits.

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
