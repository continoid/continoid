# Continoid

Continoid connects Android phones and tablets to a Mac over Wi-Fi or USB: sync the clipboard, forward notifications and one-time codes, handle calls and text messages, and transfer or browse files (`com.continoid.app`).

**Stable downloads** are on [GitHub Releases](https://github.com/continoid/continoid/releases/latest).
The [user guide](docs/user-guide.md) follows the source tree. See the [changelog](CHANGELOG.md#unreleased)
for the 1.0.7 draft and subsequent work since [1.0.6](https://github.com/continoid/continoid/releases/tag/v1.0.6).

## Install

Requires macOS 13 or later and Android 8 or later. Android downloads support ARM64, 32-bit ARM (`armeabi-v7a`), and x86_64 devices.

- **Mac (Homebrew):**
  ```sh
  brew tap continoid/tap && brew trust --cask continoid/tap/continoid && brew install --cask continoid/tap/continoid
  ```
  Homebrew 7 requires explicitly tapping and trusting third-party casks; this trusts only Continoid's cask. Continoid is ad-hoc signed without an Apple Developer ID certificate; the Homebrew cask removes the download quarantine attribute automatically.
- **Mac (DMG):** download `Continoid-<version>-macOS.dmg` for Apple silicon or `Continoid-<version>-macOS-x86_64.dmg` for Intel from [Releases](https://github.com/continoid/continoid/releases), drag `Continoid.app` to Applications, and allow it once in **System Settings → Privacy & Security** if Gatekeeper prompts.
- **Android (APK):** open Continoid on your Mac, go to **Settings → Pair a new device → Show download QR**, and scan the QR code with your Android phone to download the APK directly. You can also download `Continoid-<version>-Android.apk` from [Releases](https://github.com/continoid/continoid/releases).
- **Browser extension:** see [browser extensions](docs/browser-extensions.md) for Chrome, Edge, Firefox, Brave, and Arc support.

Release packages include `Continoid-<version>-Android.apk`, separate macOS DMG and ZIP downloads for Apple silicon and Intel, browser extension zips, and `SHA256SUMS`.

In-app updates and optional hosted services are configured in [continoid-edition.properties](continoid-edition.properties). Pair over Wi-Fi or a compatible USB data cable with no accounts or servers. Both apps include Stable and Beta update channels.

## What it does

- **Clipboard:** Mac to phone is automatic; phone to Mac is automatic while Continoid is open, otherwise one tap. Images, files, and long text work too.
- **Notifications:** Phone notifications appear on your active Mac; other paired Macs receive them quietly. Mute notifications on a Mac for an hour or a day without touching the phone.
- **Privacy lock:** Require Touch ID or your Mac password before texts, calls, photos, files, or a phone screen appear.
- **Calls:** Incoming call card and a Calls window to dial, search contacts, and pick a SIM. Media pauses or mutes during calls and resumes afterward.
- **Texts and codes:** Read and reply to SMS conversations on the Mac. One-time codes from texts and supported email notifications appear in a Copy code card.
- **Files and folders:** Send files and folders in either direction, resume interrupted transfers, and browse the phone's granted folders and photos from the Mac.
- **Browser:** Send the active tab or any link from Chrome, Edge, Firefox, Brave, or Arc with the [browser extension](docs/browser-extensions.md).
- **Remote control and screen sharing:** Use the phone as a touchpad/keyboard/slides remote, view and control the phone's screen from the Mac, view and control the Mac's screen from the phone, or use an Android tablet as an extended Mac display.
- **USB:** Pair or connect through a data cable using Android Open Accessory. Continoid prefers USB when available, reconnects over Wi-Fi when unplugged, and can resume screen sharing and an extended display during a brief route change. [USB setup](docs/user-guide.md#connect-over-usb).
- **Away from home:** Pair and connect over Tailscale, or configure an optional self-hosted encrypted relay ([deploy guide](docs/connect-anywhere-deploy.md)).

Most features are off until enabled in setup or Settings, and permissions are requested only when needed. See the [user guide](docs/user-guide.md) and [compatibility notes](docs/compatibility.md).

### In development

- [Use the macOS CLI](docs/cli-machines.md) to send, fetch, and list files between trusted Macs from a terminal or script.
- [Queue files for a paired device](docs/user-guide.md#send-when-back-online) for up to 24 hours and cancel them in Transfers. On Android, a separate action sends the latest accessible screen capture to the Mac named in the notification.
- [Keep a draft per phone and conversation](docs/user-guide.md#text-messages), check an unconfirmed send before retrying and [browse phone contacts](docs/user-guide.md#calls) in the Calls window.
- [Read codes from shortened messages](docs/user-guide.md#codes-from-messages) when both apps support the expanded preview. Review the [new local app permission](docs/local-agent-codes.md) before enabling it.

## Repository

```text
android/              Kotlin + Jetpack Compose Android app
macos/                Swift + SwiftUI macOS menu-bar app
rust/                 Connect anywhere core, rendezvous server, and browser native host
rust/cli/             macOS command-line client
protocol/             Wire protocol schemas, message contract, and test vectors
extensions/browser/   Manifest V3 extension for Chrome, Edge, and Firefox
packaging/homebrew/   Homebrew Cask template for continoid/homebrew-tap
server/               Docker Compose stacks for optional self-hosted rendezvous and TURN relays
docs/                 User, architecture, security, and release documentation
```

## Developer guide

Start with the [architecture guide](docs/architecture.md) to trace a message across the apps.
See [Running the checks](CONTRIBUTING.md#running-the-checks) for one-time setup and tool versions.
From the repository root, run the shared checks and the checks for each platform you change.

```sh
./scripts/check.sh shared
./scripts/check.sh android
./scripts/check.sh macos
```

### Protocol and stored data rules

- Document wire changes in [docs/protocol.md](docs/protocol.md) and register every message kind in [protocol/messages.json](protocol/messages.json) before implementing. Contract tests verify parity across Android and macOS.
- Keep `protocol/test-vectors/` frozen across platforms ([protocol-v1.md](docs/protocol-v1.md), checked with `python3 protocol/tools/v1_freeze.py --check`).
- File format or settings changes require migrations, fixtures, and tests ([upgrade-policy.md](docs/upgrade-policy.md)).

### Releases

Releases are published via [.github/workflows/release.yml](.github/workflows/release.yml) when pushing `v*` tags (and support manual `workflow_dispatch`). See [PUBLISHING.md](PUBLISHING.md) and [docs/releasing.md](docs/releasing.md) for signing keys, Sparkle channels, and Homebrew tap setup.

## Licence

Continoid is free software under the [GNU Affero General Public License, version 3](LICENSE) (`AGPL-3.0-only`). Third-party notices and inherited MIT attribution are preserved in [NOTICE](NOTICE) and [licences/](licences).

The licence covers the code, not the Continoid name or icon; see [TRADEMARK.md](TRADEMARK.md).

## Contributing

Visit the [Continoid website](https://continoid.github.io/) or [support development](https://buymeacoffee.com/continoid).

See [CONTRIBUTING.md](CONTRIBUTING.md) for commit sign-off (DCO) and review expectations, [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), and [SECURITY.md](SECURITY.md) for private security advisories.
