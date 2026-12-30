#!/bin/sh
# The throwaway Mac test instance the stress, soak, acceptance and cross-version runs use (docs/testing-stress.md,
# docs/acceptance-1.0.md). Sourced by stress-mac.sh, or run as
#   STRESS_MAC_BID=com.continoid.app.test.<label> STRESS_MAC_PORT=<port> STRESS_MAC_SERVICE=_<type>._tcp \
#     sh scripts/continoid/stress-instance.sh <debug .app> <instance .app>
# BID, PORT and SERVICE come from those variables; CONTINOID_ROOT is the repository.
BID=${BID:-${STRESS_MAC_BID:-com.continoid.app.test.stress}}
PORT=${PORT:-${STRESS_MAC_PORT:-42497}}
SERVICE=${SERVICE:-${STRESS_MAC_SERVICE:-_continoidst._tcp}}
CONTINOID_ROOT=${CONTINOID_ROOT:-$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)}

# The throwaway instance from a debug app: its own bundle ID, port, Bonjour type and preferences, the update feed off,
# the synthetic screen (so it never asks macOS for Screen Recording or Accessibility) and an ad-hoc signature. Its
# clipboard is a private pasteboard of its own (AppPasteboard), never the Mac's.
make_instance() {
  src=$1 app=$2
  rm -rf "$app"
  mkdir -p "$(dirname "$app")"
  ditto "$src" "$app"
  PL="$app/Contents/Info.plist"
  PB=/usr/libexec/PlistBuddy
  "$PB" -c "Set :CFBundleIdentifier $BID" "$PL"
  "$PB" -c "Set :CFBundleName Continoid Stress" "$PL"
  for k in CFBundleDisplayName ContinoidTestInstance ContinoidTestPort ContinoidTestServiceType ContinoidTestScreenSource CFBundleURLTypes \
    NSServices ContinoidConnectControlURL SUEnableAutomaticChecks; do
    "$PB" -c "Delete :$k" "$PL" 2>/dev/null || true
  done
  "$PB" -c "Add :CFBundleDisplayName string Continoid Stress" "$PL"
  "$PB" -c "Add :ContinoidTestInstance bool true" "$PL"
  "$PB" -c "Add :ContinoidTestPort integer $PORT" "$PL"
  "$PB" -c "Add :ContinoidTestServiceType string $SERVICE." "$PL"
  "$PB" -c "Add :ContinoidTestScreenSource string synthetic" "$PL"
  "$PB" -c "Set :NSBonjourServices:0 $SERVICE" "$PL"
  "$PB" -c "Delete :SUFeedURL" "$PL" 2>/dev/null || true
  "$PB" -c "Add :SUEnableAutomaticChecks bool false" "$PL"
  rm -rf "$app/Contents/PlugIns" "$app/Contents/Resources/Metadata.appintents"
  codesign --force --sign - --entitlements "$CONTINOID_ROOT/macos/Resources/Continoid.entitlements" \
    --requirements "=designated => identifier \"$BID\"" "$app" >/dev/null 2>&1
  codesign --verify --deep --strict "$app"
}

if [ "$(basename -- "$0")" = stress-instance.sh ] && [ $# -eq 2 ]; then
  case $BID in *[!A-Za-z0-9.-]*) echo "Invalid test bundle ID" >&2; exit 2 ;; esac
  case $BID in com.continoid.app.test.?*) ;; *) echo "STRESS_MAC_BID must be com.continoid.app.test.<label>" >&2; exit 2 ;; esac
  set -eu
  make_instance "$1" "$2"
fi
