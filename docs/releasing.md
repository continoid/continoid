# Releasing Continoid

Continoid publishes a signed Android APK, macOS DMG and ZIP packages for Apple silicon and Intel, browser extension packages, and `SHA256SUMS` from GitHub Actions when a `v*` tag is pushed (or when `.github/workflows/release.yml` is dispatched manually).

## Android signing

The verified Android pairing link uses the website repository's `.well-known/assetlinks.json`.
Publish it with `/pair/` before shipping the app link, and keep the package name and public signing
certificate fingerprint in sync with `continoid-edition.properties`. Android verifies the release
certificate, so use a release-signed APK to test automatic opening on a phone.

Create one long-lived release keystore (`keytool`) and keep offline backups. Every APK update must be signed with the same key:

```sh
keytool -genkeypair -v -keystore continoid-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias continoid
```

Add these secrets under **Settings → Secrets and variables → Actions** in `continoid/continoid`:

- `ANDROID_KEYSTORE_BASE64`: base64 text of `continoid-release.jks`
- `ANDROID_STORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`

The APK includes `arm64-v8a`, `armeabi-v7a` and `x86_64` native libraries. The release workflow builds the Rust core for all three architectures.
The development workflow checks the package ID, version name, version code, all three native
libraries and 16 KiB page alignment before staging. For a signed APK, every signer must match
the configured `ANDROID_CERT_SHA256`. Without a keystore the workflow can stage an unsigned
APK, which Android cannot install.

To check a built release APK locally, provide the expected metadata from the same build:

```sh
CONTINOID_VERSION_NAME="$version" CONTINOID_BUILD_NUMBER="$build_number" \
  sh scripts/continoid/check-release-apk.sh "$apk" signed
```

## macOS builds and Homebrew

Continoid distributes macOS releases directly on GitHub Releases and through Homebrew (`continoid/homebrew-tap`) without requiring an Apple Developer ID membership or Mac App Store submission.

- Builds are ad-hoc signed with an explicit designated requirement (`identifier "com.continoid.app"`) in `macos/build-app.sh`.
- `macos/package-release.sh` builds a package for the selected architecture (`CONTINOID_MAC_ARCH=arm64` or `x86_64`). The release workflow builds both, verifies that every embedded executable matches its architecture, and signs each update archive for its own Sparkle feed. Apple silicon uses `appcast.xml` and Intel uses `appcast-intel.xml`. Intel users of the manually updated 1.0.3 supplement can enable the in-app update controls after installing the next Intel release.
- Pairing identity and trust live in `~/Library/Application Support/com.continoid.app/trust-v3.json` (`0600`) so updates never trigger repeated macOS Keychain prompts ([docs/continoid-mac-signing.md](continoid-mac-signing.md)).
- The Homebrew cask template is in [packaging/homebrew/Casks/continoid.rb](../packaging/homebrew/Casks/continoid.rb). Copy it to `Casks/continoid.rb` in `continoid/homebrew-tap`.
- Adding a `HOMEBREW_TAP_TOKEN` repository secret (with write access to `continoid/homebrew-tap`) lets `.github/workflows/release.yml` update the cask automatically on stable releases via `scripts/continoid/bump-cask.py`.
- The release workflow updates the two Homebrew cask architecture entries with their corresponding installers and checksums.

## In-app updates (optional)

In-app self-updates (Sparkle on macOS and HTTPS channel feeds on Android) can be enabled in [continoid-edition.properties](../continoid-edition.properties) once you configure a Sparkle Ed25519 key:

1. Generate an Ed25519 key pair, store the base64 32-byte private seed as `SPARKLE_ED_PRIVATE_KEY` in GitHub Actions Secrets, and set `SPARKLE_PUBLIC_ED_KEY` to the base64 public key in `continoid-edition.properties`.
2. Set `ANDROID_CERT_SHA256` (from `keytool -list -v`) and `APP_UPDATES_ENABLED=true` in `continoid-edition.properties`.
3. With the Sparkle key configured, the workflow assembles `SHA256SUMS`, CycloneDX SBOMs,
   provenance and update feeds. Sparkle archive signatures appear in the channel metadata and
   per-architecture appcasts. The workflow verifies the assembled directory before publishing.
   Without the key, the workflow stages the installers, extensions and checksums and skips
   update feed publishing.

Stable and Beta are the active update channels. As of 1.0.5, Nightly selections migrate to Beta and publishing removes the retired Nightly feed and appcast entries.

## Cutting a release

1. Update `RELEASE_NOTES.md`, `CHANGELOG.md` and `EDITION_NEXT_VERSION` in `continoid-edition.properties`.
   The notes become the public GitHub release body, so keep checkout-only claims in the
   changelog until they are selected for the release. Match the requested version to
   `EDITION_NEXT_VERSION` and the release notes heading. For example, verify the 1.0.7 draft with
   `python3 scripts/continoid/release_tools.py version stable --version 1.0.7 --notes-file RELEASE_NOTES.md`.
   Commit with DCO sign-off and wait for the `Build` workflow on `main` to pass.
2. Create and push an annotated tag such as `v1.0.0` or `v1.0.0-beta.1` (or use `python3 scripts/continoid/cut-release.py beta --notes-file notes.md --push`).
3. Wait for `.github/workflows/release.yml` to finish and verify the attached assets, update feeds and Homebrew tap. Then update the website download fallbacks and release information in `continoid/continoid.github.io`.
