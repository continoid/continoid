#!/bin/sh
# Verifies a Continoid release APK (used by .github/workflows/release.yml).
set -eu
. "$(dirname -- "$0")/common.sh"
. "$CONTINOID_ROOT/scripts/continoid/android-apk-check.sh"
apk=${1:?usage: check-release-apk.sh <apk> [signed|unsigned]}
mode=${2:-signed}
case "$mode" in
  signed|unsigned) ;;
  *) echo "usage: check-release-apk.sh <apk> [signed|unsigned]" >&2; exit 2 ;;
esac
check_release_apk "$apk" "$mode"
