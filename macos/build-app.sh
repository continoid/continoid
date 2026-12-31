#!/bin/sh
set -eu

SDK_PATH="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
SDK_VERSION=$(xcrun --sdk "$SDK_PATH" --show-sdk-version)
CACHE_ROOT="${TMPDIR:-/private/tmp}/continoid-swift-build"
CONFIGURATION="${CONFIGURATION:-debug}"
BUILD_PATH=".build/$CONFIGURATION"
TARGET_ARCH="${CONTINOID_MAC_ARCH:-}"
case "${CONTINOID_MAC_ARCH:-}" in
  '') ;;
  arm64|x86_64)
    BUILD_PATH=".build/$CONTINOID_MAC_ARCH-apple-macosx/$CONFIGURATION" ;;
  *) echo "CONTINOID_MAC_ARCH must be arm64 or x86_64" >&2; exit 2 ;;
esac

# A CI worker may have Xcode but no Rust yet. Prepare this declared dependency before the
# packaging build, rather than compiling the app and only then discovering Cargo is absent.
. ../scripts/continoid/rust-env.sh
continoid_prepare_macos_rust "$(cd .. && pwd)" "$CONFIGURATION"

# Continoid edition settings live in continoid-edition.properties at the repository root.
edition_value() {
  value=$(sed -n "s/^$1=//p" ../continoid-edition.properties | tail -n 1)
  [ -n "$value" ] || { echo "continoid-edition.properties is missing $1" >&2; exit 1; }
  printf '%s' "$value"
}
EDITION_APP_ID=$(edition_value EDITION_APP_ID)
APP_NAME=$(edition_value EDITION_MAC_APP_NAME)
FEED_BASE_URL=$(edition_value UPDATE_FEED_BASE_URL)
APP_PATH="$BUILD_PATH/$APP_NAME.app"

# CI supplies a bounded worker allocation. Ordinary local builds keep SwiftPM's defaults.
set --
if [ -n "${CONTINOID_CI_CPU:-}" ]; then
  case "$CONTINOID_CI_CPU" in *[!0-9]*) echo "CONTINOID_CI_CPU must be a positive integer" >&2; exit 2;; esac
  [ "${#CONTINOID_CI_CPU}" -le 3 ] && [ "$CONTINOID_CI_CPU" -gt 0 ] || { echo "CONTINOID_CI_CPU must be a positive integer" >&2; exit 2; }
  set -- --jobs "$CONTINOID_CI_CPU"
fi
# Extra swift build flags from the release script (word-split on purpose, e.g. "--disable-index-store").
# shellcheck disable=SC2086
[ -z "${CONTINOID_SWIFT_BUILD_FLAGS:-}" ] || set -- "$@" $CONTINOID_SWIFT_BUILD_FLAGS
# Swift Build can pass the deployment target as both the minimum and SDK
# version. AppKit uses the linked SDK to choose the appearance of controls.
build_swift() {
  env SDKROOT="$SDK_PATH" \
    CLANG_MODULE_CACHE_PATH="$CACHE_ROOT/clang" \
    SWIFTPM_MODULECACHE_OVERRIDE="$CACHE_ROOT/swift" \
    swift build -c "$CONFIGURATION" --sdk "$SDK_PATH" "$@" \
      -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' \
      -Xlinker -platform_version -Xlinker macos -Xlinker 13.0 -Xlinker "$SDK_VERSION"
}
if [ -n "$TARGET_ARCH" ]; then
  build_swift "$@" --arch "$TARGET_ARCH"
else
  build_swift "$@"
fi

LINKED_SDK=$(xcrun vtool -show-build "$BUILD_PATH/ContinoidMac" | awk '$1 == "sdk" { print $2; exit }')
if [ "${LINKED_SDK%%.*}" != "${SDK_VERSION%%.*}" ]; then
  echo "error: linked macOS SDK $LINKED_SDK does not match selected SDK $SDK_VERSION" >&2
  exit 1
fi

rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS"
mkdir -p "$APP_PATH/Contents/Resources"
mkdir -p "$APP_PATH/Contents/Frameworks"
cp "$BUILD_PATH/ContinoidMac" "$APP_PATH/Contents/MacOS/ContinoidMac"
APP_ARCH=$(lipo -archs "$APP_PATH/Contents/MacOS/ContinoidMac")
case "$APP_ARCH" in
  arm64) APPCAST=appcast.xml ;;
  x86_64) APPCAST=appcast-intel.xml ;;
  *) echo "error: expected a single supported architecture, found $APP_ARCH" >&2; exit 1 ;;
esac
[ -z "$TARGET_ARCH" ] || [ "$APP_ARCH" = "$TARGET_ARCH" ] || { echo "error: expected $TARGET_ARCH, found $APP_ARCH" >&2; exit 1; }
# Embed the matching signed Android artifact for the temporary local pairing page.
PAIRING_APK="${CONTINOID_ANDROID_PAIRING_APK:-}"
if [ -z "$PAIRING_APK" ] && [ "$CONFIGURATION" = debug ] &&
   [ -f ../android/app/build/outputs/apk/debug/app-debug.apk ]; then
  PAIRING_APK=../android/app/build/outputs/apk/debug/app-debug.apk
fi
if [ -n "$PAIRING_APK" ]; then
  test -s "$PAIRING_APK"
  cp "$PAIRING_APK" "$APP_PATH/Contents/Resources/Continoid-Android.apk"
fi
cp "Resources/Info.plist" "$APP_PATH/Contents/Info.plist"
PLIST_BUDDY=/usr/libexec/PlistBuddy
SPARKLE_KEY=${SPARKLE_PUBLIC_ED_KEY:-$(sed -n 's/^SPARKLE_PUBLIC_ED_KEY=//p' ../continoid-edition.properties)}
# Keep independent signed appcasts so an Intel Mac can never receive the Apple silicon archive.
if [ "$(edition_value APP_UPDATES_ENABLED)" = true ]; then
  if [ -z "$SPARKLE_KEY" ]; then
    echo "Set SPARKLE_PUBLIC_ED_KEY to enable Continoid updates." >&2
    exit 1
  fi
  "$PLIST_BUDDY" -c "Add :SUPublicEDKey string $SPARKLE_KEY" "$APP_PATH/Contents/Info.plist"
  "$PLIST_BUDDY" -c "Add :SUFeedURL string $FEED_BASE_URL/$APPCAST" "$APP_PATH/Contents/Info.plist"
else
  "$PLIST_BUDDY" -c "Set :SUEnableAutomaticChecks false" "$APP_PATH/Contents/Info.plist"
fi
# Codes from messages > On this Mac: the model manifest (updates without an app update), and the
# only place model files may come from.
# Connect anywhere: the control service (docs/connect-anywhere.md). Empty means "no Continoid service".
CONNECT_CONTROL_URL=$(sed -n "s/^CONNECT_CONTROL_URL=//p" ../continoid-edition.properties | tail -n 1)
if [ -n "$CONNECT_CONTROL_URL" ]; then
  "$PLIST_BUDDY" -c "Add :ContinoidConnectControlURL string $CONNECT_CONTROL_URL" "$APP_PATH/Contents/Info.plist"
fi
CODE_MODEL_MANIFEST_URL=$(sed -n "s/^OTP_MODEL_MANIFEST_URL=//p" ../continoid-edition.properties | tail -n 1)
ASSET_URL_PREFIX=$(edition_value UPDATE_ASSET_URL_PREFIX)
if [ -n "$CODE_MODEL_MANIFEST_URL" ]; then
  "$PLIST_BUDDY" -c "Add :ContinoidCodeModelManifestURL string $CODE_MODEL_MANIFEST_URL" "$APP_PATH/Contents/Info.plist"
fi
"$PLIST_BUDDY" -c "Add :ContinoidAssetURLPrefix string $ASSET_URL_PREFIX" "$APP_PATH/Contents/Info.plist"
test "$("$PLIST_BUDDY" -c "Print :CFBundleIdentifier" "$APP_PATH/Contents/Info.plist")" = "$EDITION_APP_ID"
# Release builds get their version from scripts/continoid (see docs/continoid-edition.md).
# Local builds are "<EDITION_NEXT_VERSION>-dev" with build 1, so any published build counts as newer.
VERSION_NAME=${CONTINOID_VERSION_NAME:-$(edition_value EDITION_NEXT_VERSION)-dev}
"$PLIST_BUDDY" -c "Set :CFBundleShortVersionString $VERSION_NAME" "$APP_PATH/Contents/Info.plist"
if [ -n "${CONTINOID_BUILD_NUMBER:-}" ]; then
  "$PLIST_BUDDY" -c "Set :CFBundleVersion $CONTINOID_BUILD_NUMBER" "$APP_PATH/Contents/Info.plist"
fi
# A local -dev build is for testing this source tree, so Sparkle must not replace it with a published
# build in the background. Check for Updates in the app still works.
case "$VERSION_NAME" in
  *-dev) "$PLIST_BUDDY" -c "Set :SUEnableAutomaticChecks false" "$APP_PATH/Contents/Info.plist" ;;
esac

# Embed Sparkle (resolved by SwiftPM as a binary framework) and let the
# executable find it inside the bundle.
SPARKLE_FRAMEWORK="$BUILD_PATH/Sparkle.framework"
if [ ! -d "$SPARKLE_FRAMEWORK" ]; then
  SPARKLE_FRAMEWORK=$(find .build/artifacts -path "*macos*/Sparkle.framework" -type d -prune | head -n 1)
fi
[ -d "$SPARKLE_FRAMEWORK" ] || { echo "Sparkle.framework not found; run swift build first" >&2; exit 1; }
ditto "$SPARKLE_FRAMEWORK" "$APP_PATH/Contents/Frameworks/Sparkle.framework"
thin_binary() {
  binary=$1
  lipo "$binary" -verify_arch "$APP_ARCH"
  if [ "$(lipo -archs "$binary")" != "$APP_ARCH" ]; then
    lipo "$binary" -thin "$APP_ARCH" -output "$binary.thin"
    [ ! -x "$binary" ] || chmod +x "$binary.thin"
    mv "$binary.thin" "$binary"
  fi
}
SPARKLE_VERSIONED="$APP_PATH/Contents/Frameworks/Sparkle.framework/Versions/B"
for binary in "$SPARKLE_VERSIONED/Sparkle" "$SPARKLE_VERSIONED/Autoupdate" \
  "$SPARKLE_VERSIONED/Updater.app/Contents/MacOS/Updater" "$SPARKLE_VERSIONED"/XPCServices/*.xpc/Contents/MacOS/*; do
  [ ! -f "$binary" ] || thin_binary "$binary"
done
# The on-device model is optional. A direct load command would make its newer OS
# requirement apply to every launch, before the runtime availability check can run.
APP_LIBRARIES=$(otool -L "$APP_PATH/Contents/MacOS/ContinoidMac")
if printf '%s\n' "$APP_LIBRARIES" | grep -q '/llama\.framework/'; then
  echo "error: ContinoidMac must load llama only on supported systems" >&2
  exit 1
fi
if ! otool -l "$APP_PATH/Contents/MacOS/ContinoidMac" | grep -Fq 'path @executable_path/../Frameworks '; then
  echo "error: missing the runtime search path for embedded frameworks" >&2
  exit 1
fi
# llama.cpp (MIT) for the on-device code model, also a SwiftPM binary framework. The release
# framework is universal; keep only the architectures the app itself was built for.
LLAMA_SLICE="llama.xcframework/macos-arm64_x86_64/llama.framework"
LLAMA_FRAMEWORK=".build/artifacts/macos/llama/$LLAMA_SLICE"
if [ ! -d "$LLAMA_FRAMEWORK" ]; then
  LLAMA_FRAMEWORK=$(find .build/artifacts -path "*/$LLAMA_SLICE" -type d -print -quit)
fi
[ -n "$LLAMA_FRAMEWORK" ] && [ -d "$LLAMA_FRAMEWORK" ] || { echo "llama.framework not found; run swift build first" >&2; exit 1; }
ditto "$LLAMA_FRAMEWORK" "$APP_PATH/Contents/Frameworks/llama.framework"
LLAMA_BINARY="$APP_PATH/Contents/Frameworks/llama.framework/Versions/A/llama"
thin_binary "$LLAMA_BINARY"
# Connect anywhere core (rust/core, AGPL-3.0-only): libcontinoid_connect.dylib, loaded with dlopen. Built for this
# Mac's architecture or the explicitly selected target; without cargo the setting says "not available".
if [ -x "$CARGO_BIN" ]; then
  CARGO_PROFILE=debug
  set -- build --manifest-path ../rust/Cargo.toml --locked
  if [ "$CONFIGURATION" = release ]; then
    CARGO_PROFILE=release
    set -- "$@" --release
  fi
  CONNECT_DYLIB="$APP_PATH/Contents/Frameworks/libcontinoid_connect.dylib"
  mkdir -p "$APP_PATH/Contents/Helpers"
  BROWSER_HOST="$APP_PATH/Contents/Helpers/continoid-browser-host"
  if [ -n "$TARGET_ARCH" ]; then
    case "$TARGET_ARCH" in arm64) target=aarch64-apple-darwin ;; x86_64) target=x86_64-apple-darwin ;; esac
    if command -v rustup >/dev/null 2>&1 && ! rustup target list --installed | grep -Fxq "$target"; then
      rustup target add "$target"
    fi
    "$CARGO_BIN" "$@" --target "$target" -p continoid-connect -p continoid-browser-host
    cp "../rust/target/$target/$CARGO_PROFILE/libcontinoid_connect.dylib" "$CONNECT_DYLIB"
    cp "../rust/target/$target/$CARGO_PROFILE/continoid-browser-host" "$BROWSER_HOST"
  else
    "$CARGO_BIN" "$@" -p continoid-connect -p continoid-browser-host
    cp "../rust/target/$CARGO_PROFILE/libcontinoid_connect.dylib" "$CONNECT_DYLIB"
    cp "../rust/target/$CARGO_PROFILE/continoid-browser-host" "$BROWSER_HOST"
  fi
  install_name_tool -id "@rpath/libcontinoid_connect.dylib" "$CONNECT_DYLIB"
  lipo "$CONNECT_DYLIB" -verify_arch "$APP_ARCH"
  lipo "$BROWSER_HOST" -verify_arch "$APP_ARCH"
  cp ../extensions/browser/native-host.json "$APP_PATH/Contents/Resources/native-host.json"
elif { [ "$CONFIGURATION" = release ] || [ "${CI:-}" = 1 ]; } && [ "${CONTINOID_CONNECT_CORE:-}" != skip ]; then
  # A release must never ship without the core; scripts/continoid/rust-toolchain.sh mac installs cargo.
  echo "error: cargo not found; release and CI builds need the Connect anywhere core (or CONTINOID_CONNECT_CORE=skip)" >&2
  exit 1
else
  echo "warning: cargo not found; building without the Connect anywhere core (it will show as not available)" >&2
fi
# The Share extension (Share > Continoid in every app): a separate sandboxed executable built with swiftc for
# the app's own architectures, signed before the app below. It only hands items to the app.
APPEX="$APP_PATH/Contents/PlugIns/ContinoidShare.appex"
mkdir -p "$APPEX/Contents/MacOS"
cp ShareExtension/Info.plist "$APPEX/Contents/Info.plist"
"$PLIST_BUDDY" -c "Set :CFBundleIdentifier $EDITION_APP_ID.share" "$APPEX/Contents/Info.plist"
for key in CFBundleShortVersionString CFBundleVersion; do
  "$PLIST_BUDDY" -c "Set :$key $("$PLIST_BUDDY" -c "Print :$key" "$APP_PATH/Contents/Info.plist")" "$APPEX/Contents/Info.plist"
done
SHARE_OPT=-Onone
[ "$CONFIGURATION" = release ] && SHARE_OPT=-O
xcrun swiftc -sdk "$SDK_PATH" -target "$APP_ARCH-apple-macos13.0" "$SHARE_OPT" -warnings-as-errors \
    -module-name ShareExtension -parse-as-library -application-extension \
    -module-cache-path "$CACHE_ROOT/share-modules" \
    -Xlinker -e -Xlinker _NSExtensionMain \
    ShareExtension/ShareViewController.swift -o "$APPEX/Contents/MacOS/ContinoidShare"
# The in-app Continoid logo mark (see branding/continoid-app-icon-master.png).
cp Resources/ContinoidMark.png "$APP_PATH/Contents/Resources/ContinoidMark.png"
# The bundled model manifest, the licences (About > Licences) and the Gemma notice.
if [ -n "$CODE_MODEL_MANIFEST_URL" ]; then
  cp Resources/otp-model.json "$APP_PATH/Contents/Resources/otp-model.json"
fi
mkdir -p "$APP_PATH/Contents/Resources/Licences"
cp ../NOTICE "$APP_PATH/Contents/Resources/Licences/NOTICE.txt"
cp ../LICENSE "$APP_PATH/Contents/Resources/Licences/LICENSE.txt"
cp ../licences/*.txt "$APP_PATH/Contents/Resources/Licences/"
# Space Grotesk and Inter (SIL OFL), with their licences.
mkdir -p "$APP_PATH/Contents/Resources/Fonts"
cp Resources/Fonts/*.ttf Resources/Fonts/*-OFL.txt "$APP_PATH/Contents/Resources/Fonts/"
for localization in Resources/*.lproj; do
  [ -d "$localization" ] || continue
  cp -R "$localization" "$APP_PATH/Contents/Resources/"
done
# Shortcuts and Siri: App Intents metadata (Metadata.appintents), which Xcode makes with
# appintentsmetadataprocessor and SwiftPM does not. The compiler already wrote the .swiftconstvalues
# files; run the processor with the flags Xcode uses. Best effort: without it the app still works,
# only its actions are missing from Shortcuts (docs/automation.md).
CONFIG_DIR=$(printf '%s' "$CONFIGURATION" | awk '{print toupper(substr($0,1,1)) substr($0,2)}')
INTENTS_OBJECTS=$(find .build/out/Intermediates.noindex/ContinoidMac.build/"$CONFIG_DIR" -type d -path "*ContinoidMac-p.build/Objects-normal/*" 2>/dev/null | head -n 1)
if [ -n "$INTENTS_OBJECTS" ] && ls "$INTENTS_OBJECTS"/*.swiftconstvalues >/dev/null 2>&1 && APPINTENTS_PROCESSOR=$(xcrun --find appintentsmetadataprocessor 2>/dev/null); then
  CONST_LIST="$CACHE_ROOT/ContinoidMac-constvalues.list"
  mkdir -p "$CACHE_ROOT"
  ls "$INTENTS_OBJECTS"/*.swiftconstvalues > "$CONST_LIST"
  ARCH=$(basename "$INTENTS_OBJECTS")
  XCODE_BUILD=$(xcodebuild -version 2>/dev/null | sed -n 's/^Build version //p')
  TOOLCHAIN_DIR=$(dirname "$(dirname "$(dirname "$APPINTENTS_PROCESSOR")")")
  if "$APPINTENTS_PROCESSOR" \
      --toolchain-dir "$TOOLCHAIN_DIR" \
      --module-name ContinoidMac --sdk-root "$SDK_PATH" --xcode-version "${XCODE_BUILD:-unknown}" \
      --platform-family macOS --deployment-target 13.0 --bundle-identifier "$EDITION_APP_ID" \
      --target-triple "$ARCH-apple-macos13.0" --binary-file "$APP_PATH/Contents/MacOS/ContinoidMac" \
      --source-file-list "$INTENTS_OBJECTS/ContinoidMac.SwiftFileList" --swift-const-vals-list "$CONST_LIST" \
      --output "$APP_PATH/Contents/Resources" --compile-time-extraction --deployment-aware-processing \
      --no-app-shortcuts-localization --force >"$CACHE_ROOT/appintents.log" 2>&1 \
      && [ -f "$APP_PATH/Contents/Resources/Metadata.appintents/extract.actionsdata" ]; then
    echo "App Intents metadata: $APP_PATH/Contents/Resources/Metadata.appintents"
  else
    echo "warning: App Intents metadata failed (see $CACHE_ROOT/appintents.log); Shortcuts will not list Continoid actions" >&2
  fi
else
  echo "warning: no .swiftconstvalues or appintentsmetadataprocessor; Shortcuts will not list Continoid actions" >&2
fi
python3 ./create-icns.py \
  "Resources/AppIcon.iconset" \
  "$APP_PATH/Contents/Resources/Continoid.icns"

# macOS 26 prefers an app icon compiled into Assets.car, while older releases
# still use Continoid.icns. Build both from the same reviewed source images.
if xcrun --find actool >/dev/null 2>&1; then
  ASSET_CATALOG="$CACHE_ROOT/ContinoidAssets.xcassets"
  APP_ICON_SET="$ASSET_CATALOG/AppIcon.appiconset"
  rm -rf "$ASSET_CATALOG"
  mkdir -p "$APP_ICON_SET"
  cp Resources/AppIcon.iconset/*.png "$APP_ICON_SET/"
  cp Resources/AppIconContents.json "$APP_ICON_SET/Contents.json"
  xcrun actool "$ASSET_CATALOG" \
    --compile "$APP_PATH/Contents/Resources" \
    --platform macosx \
    --minimum-deployment-target 13.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$CACHE_ROOT/ContinoidAppIcon.plist"
  test -f "$APP_PATH/Contents/Resources/Assets.car"
else
  echo "warning: actool is unavailable; keeping the compatible Continoid.icns icon only" >&2
fi
# Sign Sparkle's nested code inside-out (Sparkle's documented order), then the
# app itself. No --deep, so the app's entitlements never reach Sparkle's helpers.
#
# Three modes:
#   MACOS_SIGNING_IDENTITY  an Apple-issued identity (Developer ID); timestamped.
#   CONTINOID_SIGNING_IDENTITY     SHA-1 of the Continoid self-signed identity, already in a keychain on
#                           the search list (scripts/continoid/build-macos.sh sets this up). The designated
#                           requirement pins the bundle ID and that certificate.
#   neither                 ad-hoc, for local development builds.
SPARKLE_VERSIONED="$APP_PATH/Contents/Frameworks/Sparkle.framework/Versions/B"
if [ -n "${MACOS_SIGNING_IDENTITY:-}" ]; then
  SIGN_MODE=apple
  APP_REQUIREMENT=""
elif [ -n "${CONTINOID_SIGNING_IDENTITY:-}" ]; then
  SIGN_MODE=continoid
  CONTINOID_LEAF=$(printf '%s' "$CONTINOID_SIGNING_IDENTITY" | tr 'A-F' 'a-f')
  printf '%s' "$CONTINOID_LEAF" | grep -Eq '^[0-9a-f]{40}$' || { echo "CONTINOID_SIGNING_IDENTITY must be a SHA-1 fingerprint" >&2; exit 1; }
  APP_REQUIREMENT="=designated => identifier \"$EDITION_APP_ID\" and certificate leaf = H\"$CONTINOID_LEAF\""
else
  SIGN_MODE=adhoc
  # Keep an explicit, stable designated requirement for ad-hoc builds. System
  # services such as Notification Center and Local Network privacy otherwise
  # see only a changing code hash after each update and can lose bundle metadata.
  APP_REQUIREMENT="=designated => identifier \"$EDITION_APP_ID\""
fi
sign_code() {
  case "$SIGN_MODE" in
    apple) codesign --force --options runtime --timestamp --sign "$MACOS_SIGNING_IDENTITY" "$@" ;;
    # Apple's timestamp service only serves Apple-issued certificates.
    continoid) codesign --force --options runtime --timestamp=none --sign "$CONTINOID_LEAF" "$@" ;;
    *) codesign --force --sign - "$@" ;;
  esac
}
for xpc in "$SPARKLE_VERSIONED"/XPCServices/*.xpc; do
  [ -d "$xpc" ] || continue
  sign_code --preserve-metadata=entitlements "$xpc"
done
sign_code "$SPARKLE_VERSIONED/Autoupdate"
sign_code "$SPARKLE_VERSIONED/Updater.app"
sign_code "$APP_PATH/Contents/Frameworks/Sparkle.framework"
sign_code "$APP_PATH/Contents/Frameworks/llama.framework"
if [ -f "$APP_PATH/Contents/Frameworks/libcontinoid_connect.dylib" ]; then
  sign_code "$APP_PATH/Contents/Frameworks/libcontinoid_connect.dylib"
fi
if [ -f "$APP_PATH/Contents/Helpers/continoid-browser-host" ]; then
  sign_code --identifier "$EDITION_APP_ID.browser-host" "$APP_PATH/Contents/Helpers/continoid-browser-host"
fi
sign_code --entitlements ShareExtension/Share.entitlements "$APPEX"
if [ -n "$APP_REQUIREMENT" ]; then
  sign_code --entitlements Resources/Continoid.entitlements --requirements "$APP_REQUIREMENT" "$APP_PATH"
else
  sign_code --entitlements Resources/Continoid.entitlements "$APP_PATH"
fi
codesign --verify --deep --strict "$APP_PATH"

echo "$APP_PATH"
