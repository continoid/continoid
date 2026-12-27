#!/bin/sh
# Copies the repository to a Mac over SSH, builds there under the shared Mac build lock,
# and brings the DMG and ZIP back. rsync to macOS hangs, so this uses tar over ssh.
# Usage: CONTINOID_VERSION_NAME=... CONTINOID_BUILD_NUMBER=... scripts/continoid/build-macos-remote.sh <host> <output-dir>
# With CONTINOID_MAC_SIGN=1 the Continoid code signing identity (CONTINOID_MAC_P12, default
# ~/.config/continoid/macos-codesign.p12, and its .password file) is piped to the Mac for this
# build only; build-macos.sh deletes it after importing it into a throwaway keychain.
set -eu
. "$(dirname -- "$0")/common.sh"

HOST=${1:?usage: build-macos-remote.sh <host> <output-dir>}
OUTPUT=${2:?usage: build-macos-remote.sh <host> <output-dir>}
: "${CONTINOID_VERSION_NAME:?set CONTINOID_VERSION_NAME}"
: "${CONTINOID_BUILD_NUMBER:?set CONTINOID_BUILD_NUMBER}"
case "$CONTINOID_VERSION_NAME" in ""|*[!0-9A-Za-z._-]*) die "invalid CONTINOID_VERSION_NAME: $CONTINOID_VERSION_NAME" ;; esac
case "$CONTINOID_BUILD_NUMBER" in ""|*[!0-9]*) die "invalid CONTINOID_BUILD_NUMBER: $CONTINOID_BUILD_NUMBER" ;; esac
# One folder per build, so two releases never share it.
REMOTE=/tmp/continoid-release-$(date -u +%Y%m%d%H%M%S)-$$
mkdir -p "$OUTPUT"
P12=${CONTINOID_MAC_P12:-$HOME/.config/continoid/macos-codesign.p12}
if [ "${CONTINOID_MAC_SIGN:-0}" = 1 ]; then
  [ -f "$P12" ] && [ -f "$P12.password" ] || die "signing identity not found at $P12 (and $P12.password)"
fi
# Never leave the source tree or signing files on the Mac, even when the build fails.
trap 'ssh "$HOST" "rm -rf $REMOTE" || true' EXIT

tar -C "$(dirname -- "$CONTINOID_ROOT")" -czf - --exclude=.git --exclude=android --exclude=macos/.build --exclude=dist --exclude=rust/target \
  "$(basename -- "$CONTINOID_ROOT")" |
  ssh "$HOST" "rm -rf $REMOTE && mkdir -p $REMOTE && tar -C $REMOTE -xzf - && mv $REMOTE/$(basename -- "$CONTINOID_ROOT") $REMOTE/src"

PAIRING_ENV=""
if [ -n "${CONTINOID_ANDROID_PAIRING_APK:-}" ]; then
  test -s "$CONTINOID_ANDROID_PAIRING_APK"
  ssh "$HOST" "umask 077 && cat > $REMOTE/pairing.apk" < "$CONTINOID_ANDROID_PAIRING_APK"
  PAIRING_ENV="CONTINOID_ANDROID_PAIRING_APK=$REMOTE/pairing.apk"
fi

SIGN_ENV=""
if [ "${CONTINOID_MAC_SIGN:-0}" = 1 ]; then
  ssh "$HOST" "umask 077 && mkdir -p $REMOTE/sign && cat > $REMOTE/sign/id.p12" < "$P12"
  ssh "$HOST" "umask 077 && cat > $REMOTE/sign/id.password" < "$P12.password"
  SIGN_ENV="CONTINOID_MAC_P12_FILE=$REMOTE/sign/id.p12 CONTINOID_MAC_P12_PASSWORD_FILE=$REMOTE/sign/id.password"
fi

ssh "$HOST" "export PATH=/opt/homebrew/bin:/usr/local/bin:\$PATH
  until mkdir /tmp/app-build-mac.lock 2>/dev/null; do echo 'waiting for the Mac build lock'; sleep 30; done
  trap 'rmdir /tmp/app-build-mac.lock' EXIT INT TERM
  cd $REMOTE/src && CONTINOID_VERSION_NAME='$CONTINOID_VERSION_NAME' CONTINOID_BUILD_NUMBER='$CONTINOID_BUILD_NUMBER' $SIGN_ENV $PAIRING_ENV \
    sh scripts/continoid/build-macos.sh $REMOTE/out"

ssh "$HOST" "tar -C $REMOTE/out -cf - ." | tar -C "$OUTPUT" -xf -
ls -l "$OUTPUT"
