# Continoid 1.0.6

Continoid connects an Android phone and a Mac locally first: sync your clipboard, handle notifications, calls, and texts, share screens, and transfer files over Wi-Fi, USB, Tailscale, or an optional self-hosted encrypted relay.

## What's new in 1.0.6

- **Tailscale reconnection:** Fixed Android not reconnecting to a Mac reached over Tailscale after pairing by address or marking it as a trusted device. Tailnet addresses now dial through the active tailnet VPN, including on mobile data, and retry when network access returns.
- **macOS reliability:** Improved on-device verification code model availability and clipboard reliability, and fixed share extension queuing, USB close races, global hotkeys, and browser helper socket setup.
- **Android reliability:** Hardened updater cancellation, clipboard change log reading, and folder journal cleanup so recovery state is retained until storage recovery succeeds.
- **Browser extension & relay:** Used alarms to clear the browser extension badge while keeping the popup gesture, hardened Connect anywhere URL checks, TURN handling, FFI, and hub compaction, and added coturn STUN health checks.
- **Packaging & tooling:** Applied `auto_updates` to all Macs in the Homebrew cask, updated Android Gradle Plugin (`com.android.application` and `com.android.library`) to `9.5.3`, and added CI concurrency cancellation.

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
