#!/bin/sh
# Package one architecture. The release workflow builds both with separate signed appcasts.
set -eu

CONTINOID_MAC_ARCH="${CONTINOID_MAC_ARCH:-$(uname -m)}"
export CONTINOID_MAC_ARCH
CONFIGURATION=release ./build-app.sh

edition_value() {
  value=$(sed -n "s/^$1=//p" ../continoid-edition.properties | tail -n 1)
  [ -n "$value" ] || { echo "continoid-edition.properties is missing $1" >&2; exit 1; }
  printf '%s' "$value"
}
APP_NAME=$(edition_value EDITION_MAC_APP_NAME)
ASSET_PREFIX=$(edition_value EDITION_ASSET_PREFIX)
OUTPUT_DIR="${OUTPUT_DIR:-dist}"
APP_PATH=".build/$CONTINOID_MAC_ARCH-apple-macosx/release/$APP_NAME.app"
ASSET_SUFFIX="macOS"
if [ "$CONTINOID_MAC_ARCH" = x86_64 ]; then
  ASSET_SUFFIX="macOS-$CONTINOID_MAC_ARCH"
fi
DMG_ROOT="${TMPDIR:-/private/tmp}/continoid-dmg-$ASSET_SUFFIX"
DMG_NAME="$ASSET_PREFIX-$ASSET_SUFFIX.dmg"
ZIP_NAME="$ASSET_PREFIX-$ASSET_SUFFIX.zip"

mkdir -p "$OUTPUT_DIR"

if [ -n "${APPLE_API_KEY_PATH:-}" ] && [ -n "${APPLE_API_KEY_ID:-}" ] && [ -n "${APPLE_API_ISSUER_ID:-}" ]; then
  NOTARY_DIR=$(mktemp -d "${TMPDIR:-/private/tmp}/continoid-notary-$ASSET_SUFFIX.XXXXXX")
  trap 'rm -rf "$NOTARY_DIR"' EXIT
  NOTARY_ZIP="$NOTARY_DIR/app.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$NOTARY_ZIP"
  xcrun notarytool submit "$NOTARY_ZIP" \
    --key "$APPLE_API_KEY_PATH" \
    --key-id "$APPLE_API_KEY_ID" \
    --issuer "$APPLE_API_ISSUER_ID" \
    --wait
  rm -rf "$NOTARY_DIR"
  trap - EXIT
  xcrun stapler staple "$APP_PATH"
  xcrun stapler validate "$APP_PATH"
fi

rm -rf "$DMG_ROOT"
mkdir -p "$DMG_ROOT"
ditto "$APP_PATH" "$DMG_ROOT/$APP_NAME.app"
ln -s /Applications "$DMG_ROOT/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_ROOT" -ov -format UDZO "$OUTPUT_DIR/$DMG_NAME"

if [ -n "${APPLE_API_KEY_PATH:-}" ] && [ -n "${APPLE_API_KEY_ID:-}" ] && [ -n "${APPLE_API_ISSUER_ID:-}" ]; then
  xcrun notarytool submit "$OUTPUT_DIR/$DMG_NAME" \
    --key "$APPLE_API_KEY_PATH" \
    --key-id "$APPLE_API_KEY_ID" \
    --issuer "$APPLE_API_ISSUER_ID" \
    --wait
  xcrun stapler staple "$OUTPUT_DIR/$DMG_NAME"
  xcrun stapler validate "$OUTPUT_DIR/$DMG_NAME"
fi

# The zip is also the Sparkle update archive (now carrying the stapled ticket).
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$OUTPUT_DIR/$ZIP_NAME"
python3 ../scripts/continoid/release_tools.py verify-macos-archive --arch "$CONTINOID_MAC_ARCH" --zip "$OUTPUT_DIR/$ZIP_NAME"
(
  cd "$OUTPUT_DIR"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > "SHA256SUMS-$ASSET_SUFFIX.txt"
  shasum -a 256 -c "SHA256SUMS-$ASSET_SUFFIX.txt"
)
