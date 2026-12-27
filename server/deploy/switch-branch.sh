#!/usr/bin/env bash
# Point a configured Dokploy deployment at a Git branch.
# Usage: server/deploy/switch-branch.sh BRANCH [--redeploy-relays]
set -euo pipefail
BRANCH=${1:?branch}
URL=${DOKPLOY_URL:?set DOKPLOY_URL to your Dokploy instance}
APP=${DOKPLOY_APP_ID:?set DOKPLOY_APP_ID to your rendezvous application ID}
KEY_FILE=${DOKPLOY_API_KEY_FILE:?set DOKPLOY_API_KEY_FILE to a file containing your API key}
read -ra RELAYS <<< "${DOKPLOY_RELAY_IDS:-}"

HDR=$(mktemp)
trap 'rm -f "$HDR"' EXIT
printf 'x-api-key: %s\nContent-Type: application/json\n' "$(cat "$KEY_FILE")" > "$HDR"
api() { curl -fsS -H @"$HDR" "${URL%/}/api/$1" "${@:2}"; }
payload() {
  python3 -c 'import json, sys; print(json.dumps(dict(zip(sys.argv[1::2], sys.argv[2::2]))))' "$@"
}

if [ "$#" -gt 2 ]; then
  echo "usage: $0 BRANCH [--redeploy-relays]" >&2
  exit 2
fi
REDEPLOY_RELAYS=${2:-}
case "$REDEPLOY_RELAYS" in
  ""|--redeploy-relays) ;;
  *) echo "usage: $0 BRANCH [--redeploy-relays]" >&2; exit 2 ;;
esac
api application.update -X POST --data "$(payload applicationId "$APP" branch "$BRANCH")" >/dev/null
for relay in ${RELAYS[@]+"${RELAYS[@]}"}; do
  api compose.update -X POST --data "$(payload composeId "$relay" branch "$BRANCH")" >/dev/null
done
api application.deploy -X POST --data "$(payload applicationId "$APP" title "Follow $BRANCH")" >/dev/null
echo "Control service redeploy queued"
if [ "$REDEPLOY_RELAYS" = --redeploy-relays ]; then
  for relay in ${RELAYS[@]+"${RELAYS[@]}"}; do
    api compose.deploy -X POST --data "$(payload composeId "$relay" title "Follow $BRANCH")" >/dev/null
  done
  echo "Relay redeploys queued"
fi
