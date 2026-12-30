# Publishing Continoid

Checklist for publishing `continoid/continoid` and `continoid/homebrew-tap` on GitHub.

## 1. Create a clean public repository (recommended)

Because earlier private history contains personal addresses and upstream merge references, publish from a fresh commit snapshot into `https://github.com/continoid/continoid` rather than pushing old commit history.

Before pushing, verify no secrets or local caches are staged:

```bash
git ls-files | grep -Ei '\.env|\.jks|\.keystore|\.p12|\.pem|\.key$|local\.properties|credentials'
```

## 2. Create the Homebrew tap repository

Homebrew requires taps to live in their own repository named `homebrew-<name>`. Create a public repository `continoid/homebrew-tap` and copy `packaging/homebrew/Casks/continoid.rb` to `Casks/continoid.rb` in that repository.

Users can then install with:

```bash
brew tap continoid/tap && brew trust --cask continoid/tap/continoid && brew install --cask continoid/tap/continoid
```

Homebrew 7 requires explicitly tapping and trusting third-party casks.

## 3. Configure GitHub Actions secrets in `continoid/continoid`

Under **Settings → Secrets and variables → Actions**:

- **Android signing (required for installable APKs):**
  Generate a release keystore once and back it up safely (`keytool -genkeypair -v -keystore continoid-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias continoid`):
  - `ANDROID_KEYSTORE_BASE64`
  - `ANDROID_STORE_PASSWORD`
  - `ANDROID_KEY_ALIAS`
  - `ANDROID_KEY_PASSWORD`
- **Sparkle Ed25519 updates (optional, free):**
  Generate an Ed25519 key pair for Sparkle, put the private base64 32-byte seed in `SPARKLE_ED_PRIVATE_KEY`, put the public base64 key into `SPARKLE_PUBLIC_ED_KEY` in `continoid-edition.properties`, and set `APP_UPDATES_ENABLED=true`.
- **Homebrew auto-bump (optional):**
  - `HOMEBREW_TAP_TOKEN`: a fine-grained PAT with `Contents: Read and write` permission on `continoid/homebrew-tap`.

No Apple Developer membership (`$99/yr`) is needed; `.github/workflows/release.yml` produces ad-hoc signed macOS `.dmg` and `.zip` builds, and the Homebrew cask handles quarantine removal.

## 4. Repository settings

- **Private vulnerability reporting:** Enable under **Settings → Code security** so `SECURITY.md` and issue links work.
- **Branch protection on `main`:** Require PRs and passing CI (`Build` and `Security`).
- **Releases:** Tagging `v1.0.0` (or `v1.0.0-beta.1`) or dispatching `.github/workflows/release.yml` builds Android (ARM64, ARM32 and x86_64), macOS (Apple silicon and Intel), and browser extension zips, writes `SHA256SUMS`, publishes the GitHub Release, and (when secrets are set) updates the Stable and Beta channel feeds, per-architecture Sparkle appcasts, and `continoid/homebrew-tap`. Once the stable release is published, update the installer fallbacks and release details in `continoid/continoid.github.io`.

See [Releasing Continoid](docs/releasing.md) for the release notes version check, expected Android
signer and package checks, and when feeds and the cask are updated.

## 5. Publish the on-device code model

The fixed `models` GitHub prerelease holds `continoid-otp-v1.gguf`, `otp-model.json` (from `macos/Resources/`), `NOTICE`, `GEMMA-TERMS-OF-USE.txt`, `GEMMA-PROHIBITED-USE-POLICY.txt` and `CODE-MODEL-TERMS.txt` (from `licences/`). The model's size and SHA-256 must match the pinned manifest. Keep `OTP_MODEL_MANIFEST_URL` pointed at that release and run `python3 scripts/continoid/release_tools.py verify-code-model` to check it before publishing an app update.
