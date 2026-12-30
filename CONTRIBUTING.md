# Contributing to Continoid

Thanks for helping. This page is the short version: what to send, how to run the checks, and the
terms your contribution comes under.

By contributing you agree that your contribution is licensed under the GNU Affero General Public
License, version 3 (`AGPL-3.0-only`), and that you have the right to license it on those terms. That
is the whole agreement; there is no copyright assignment and no CLA.

## Before you write code

- **Open an issue first** for anything bigger than a bug fix or a small cleanup: a new feature, a
  new message kind, a change to the wire protocol, a new dependency. It is easier to agree on the
  shape than to rework a pull request.
- **Plugin proposals** should define capabilities, message schemas, permissions, privacy impact and
  failure behaviour before any code.
- **Search the issues** for the same problem, and say what you already tried.
- **Do not send secrets or personal data.** No real clipboard contents, message text, phone numbers,
  keystores, signing keys, `.env` files or logs from someone else's device. Test fixtures use fake
  values (`/Users/test`, `+91 98765 43210`).

## Sending a change

1. Fork, branch from `main`, keep the change narrowly scoped and independently testable.
2. Write the tests with the change. Both apps have test suites and CI runs them.
3. Sign off every commit, which certifies the Developer Certificate of Origin 1.1
   (<https://developercertificate.org/>):

   ```bash
   git commit -s -m "Fix the clipboard race on wake"
   ```

   The sign-off is a `Signed-off-by: Your Name <you@example.com>` line. Use your real name and an
   address you can be reached at. `git rebase --signoff main` adds it to a branch you already wrote.
4. Open a pull request and fill in the template. Link the issue it closes.
5. Keep the pull request to one subject. Separate refactors from behaviour changes.

## Running the checks

The [pull request workflow](.github/workflows/ci.yml) runs the same [check script](scripts/check.sh)
you can run locally. Start at the repository root. Run the shared checks and whichever app checks
apply to your change. Mention any checks you could not run in your pull request.

| Command | What it checks |
| --- | --- |
| `./scripts/check.sh shared` | Rust workspace, protocol contract and frozen vectors, browser extension and native host, release scripts and CI tooling |
| `./scripts/check.sh android` | App and discovery lint and unit tests, then the debug APK |
| `./scripts/check.sh macos` | Packaging scripts and metadata, Swift tests with warnings as errors, then the debug app |

### Shared checks

Use Linux or macOS with Git, stable Rust and Cargo, Python 3.13 and Node.js 22. The browser
helper tests need local Unix sockets. The release tests use temporary repositories and test keys.
Create a virtual environment once and activate it again in each new shell.

```sh
python3 -m venv .venv
. .venv/bin/activate
python3 -m pip install -r ci/requirements.txt
./scripts/check.sh shared
```

### Native apps

Both apps use Rust for Connect anywhere. The optional setup commands below install missing
tools via [rustup and the Android SDK manager](scripts/continoid/rust-toolchain.sh).

- **Android** needs JDK 17, Android SDK 36, CMake 3.22.1 and the NDK version in
  [the app build file](android/app/build.gradle.kts). Set `ANDROID_HOME` to the SDK directory
  and run `sh scripts/continoid/rust-toolchain.sh android` to prepare the NDK, Rust targets
  and cargo-ndk. The debug APK is `android/app/build/outputs/apk/debug/app-debug.apk`.
- **macOS** needs macOS 13 or later, Xcode with Swift 5.10 or later and Python 3.
  Run `sh scripts/continoid/rust-toolchain.sh mac` if Rust is missing. The check runs
  `./build-app.sh` in `macos/`. Open `macos/.build/debug/Continoid.app` for manual testing.
  Build Android first if you want the local pairing page to include the debug APK.

To inspect the Mac settings UI, run the following from the repository root. This opts into
the screenshot tests and keeps their output under the ignored build directory.

```sh
(cd macos && CONTINOID_SCREENSHOT_DIR="$PWD/.build/reports" swift test --filter SettingsSearchScreenshots)
```

The [architecture guide](docs/architecture.md) maps features to source files. For changes that
cross devices, also check the [compatibility notes](docs/compatibility.md) and describe which
devices and connection routes you exercised.

## Rules the code follows

- **Protocol first.** Document a protocol change in [docs/protocol.md](docs/protocol.md) before you
  implement it; the compatibility rules are in
  [docs/protocol-contract.md](docs/protocol-contract.md). Every message kind goes in
  `protocol/messages.json`, and a test on each platform fails if code uses a kind that is missing.
- **Frozen vectors.** `protocol/test-vectors/` holds golden vectors both platforms must match.
  Change one only with a protocol change, and update both platforms in the same pull request.
- **Copy.** English is British ("licence", "colour", "cancel" not "canceled"), and no table or string
  uses an em dash. Russian strings are translated, not left in English, except where a product name
  or a support report is deliberately English.
- **Accessibility.** New controls need a label, a keyboard path on the Mac, and a sensible focus
  order. Screens are checked at 200% text size.
- **Security.** The threat model is in [SECURITY.md](SECURITY.md). New network input is untrusted;
  new permissions need a reason and a place in the setup flow.

## Review

A maintainer reviews every pull request. Expect questions about the threat model, the failure path
and the tests rather than about style. Changes that touch pairing, crypto, permissions or the
protocol need a second reviewer.

## Code of conduct

Participation is covered by [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
