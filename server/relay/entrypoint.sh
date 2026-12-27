#!/bin/sh
# Renders turnserver.conf from the template and the environment into /run/coturn (a tmpfs),
# then runs coturn. TURN_SECRET must be hex (openssl rand -hex 32), so it is safe in sed.
set -eu
: "${TURN_SECRET:?TURN_SECRET is required}"
: "${EXTERNAL_IP:?EXTERNAL_IP is required (public address, or public/private when behind NAT)}"
case "$TURN_SECRET" in *[!0-9a-f]*) echo "TURN_SECRET must be lowercase hex" >&2; exit 1;; esac
is_ipv4() (
  case "$1" in ""|.*|*.|*..*|*[!0-9.]*) return 1;; esac
  old_ifs=$IFS
  IFS=.
  set -f
  set -- $1
  set +f
  IFS=$old_ifs
  [ $# -eq 4 ] || return 1
  for octet in "$@"; do
    case "$octet" in ""|*[!0-9]*|????*|0?*) return 1;; esac
    [ "$octet" -le 255 ] || return 1
  done
)
is_ipv6() (
  ip=$1
  case "$ip" in
    ""|*[!0-9a-fA-F:.]*|*:::*) return 1;;
    :*[!:]*) case "$ip" in ::*) ;; *) return 1;; esac;;
  esac
  case "$ip" in
    :) return 1;;
    *:*) ;;
    *) return 1;;
  esac
  case "$ip" in *::*::*) return 1;; esac
  case "$ip" in
    *:) case "$ip" in *::) ;; *) return 1;; esac;;
  esac
  has_dd=0
  case "$ip" in
    *::*)
      has_dd=1
      left=${ip%%::*}
      right=${ip#*::}
      ;;
    *)
      left=$ip
      right=""
      ;;
  esac
  count=0
  check_groups() {
    part=$1
    allow_v4=$2
    [ -n "$part" ] || return 0
    old_ifs=$IFS
    IFS=:
    set -f
    set -- $part
    set +f
    IFS=$old_ifs
    i=0
    total=$#
    for g in "$@"; do
      i=$((i + 1))
      case "$g" in
        *.*)
          [ "$allow_v4" -eq 1 ] && [ "$i" -eq "$total" ] || return 1
          is_ipv4 "$g" || return 1
          count=$((count + 2))
          ;;
        *)
          case "$g" in ""|*[!0-9a-fA-F]*|?????*) return 1;; esac
          count=$((count + 1))
          ;;
      esac
    done
  }
  case "$left" in *.*) [ "$has_dd" -eq 0 ] && [ -z "$right" ] || return 1;; esac
  if [ "$has_dd" -eq 1 ]; then
    check_groups "$left" 0 || return 1
    check_groups "$right" 1 || return 1
    [ "$count" -le 7 ] || return 1
  else
    check_groups "$left" 1 || return 1
    [ "$count" -eq 8 ] || return 1
  fi
)
is_ip() {
  is_ipv4 "$1" || is_ipv6 "$1"
}
check_ip() {
  if ! is_ip "$2"; then echo "$1 must be a valid IP address" >&2; exit 1; fi
}
check_ip_pair() {
  case "$2" in
    */*/*|/*|*/) echo "$1 must be an IP address or public/private IP pair" >&2; exit 1;;
    */*)
      left=${2%%/*}
      right=${2#*/}
      if ! is_ip "$left" || ! is_ip "$right"; then
        echo "$1 must be an IP address or public/private IP pair" >&2; exit 1
      fi
      ;;
    *)
      if ! is_ip "$2"; then
        echo "$1 must be an IP address or public/private IP pair" >&2; exit 1
      fi
      ;;
  esac
}
check_ip_range() {
  case "$2" in
    "") echo "$1 must be an IP address, range, or CIDR prefix" >&2; exit 1;;
    *-*-*|*-*/*|*/*-*|*/*/*|-*|*-|/*|*/) echo "$1 must be an IP address, range, or CIDR prefix" >&2; exit 1;;
    *-*)
      left=${2%%-*}
      right=${2#*-}
      if ! is_ip "$left" || ! is_ip "$right"; then
        echo "$1 must be a valid IP range" >&2; exit 1
      fi
      ;;
    */*)
      left=${2%%/*}
      prefix=${2#*/}
      case "$prefix" in ""|*[!0-9]*|????*|0?*) echo "$1 must be a valid CIDR prefix" >&2; exit 1;; esac
      if is_ipv4 "$left"; then
        [ "$prefix" -le 32 ] || { echo "$1 must be a valid IPv4 CIDR prefix" >&2; exit 1; }
      elif is_ipv6 "$left"; then
        [ "$prefix" -le 128 ] || { echo "$1 must be a valid IPv6 CIDR prefix" >&2; exit 1; }
      else
        echo "$1 must be a valid CIDR prefix" >&2; exit 1
      fi
      ;;
    *)
      if ! is_ip "$2"; then echo "$1 must be a valid IP address" >&2; exit 1; fi
      ;;
  esac
}
check_port() {
  case "$2" in ""|*[!0-9]*|0*|??????*) echo "$1 must be a port between 1 and 65535" >&2; exit 1;; esac
  if [ "$2" -lt 1 ] || [ "$2" -gt 65535 ]; then echo "$1 must be a port between 1 and 65535" >&2; exit 1; fi
}
check_uint() {
  case "$2" in ""|*[!0-9]*|0?*|?????????????*) echo "$1 must be a non-negative integer (up to 12 digits)" >&2; exit 1;; esac
}
check_ip_pair EXTERNAL_IP "$EXTERNAL_IP"
LISTEN_PORT=${LISTEN_PORT:-3478}
MIN_PORT=${MIN_PORT:-61000}
MAX_PORT=${MAX_PORT:-62999}
TOTAL_QUOTA=${TOTAL_QUOTA:-300}
BPS_CAPACITY=${BPS_CAPACITY:-25000000}
check_port LISTEN_PORT "$LISTEN_PORT"
check_port MIN_PORT "$MIN_PORT"
check_port MAX_PORT "$MAX_PORT"
if [ "$MIN_PORT" -gt "$MAX_PORT" ]; then echo "MIN_PORT must be <= MAX_PORT" >&2; exit 1; fi
check_uint TOTAL_QUOTA "$TOTAL_QUOTA"
check_uint BPS_CAPACITY "$BPS_CAPACITY"
if [ -n "${LISTENING_IP:-}" ]; then check_ip LISTENING_IP "$LISTENING_IP"; fi
if [ -n "${ALLOWED_PEER_IP:-}" ]; then check_ip_range ALLOWED_PEER_IP "$ALLOWED_PEER_IP"; fi
umask 077
sed \
  -e "s|@TURN_SECRET@|$TURN_SECRET|" \
  -e "s|@EXTERNAL_IP@|$EXTERNAL_IP|" \
  -e "s|@LISTEN_PORT@|$LISTEN_PORT|" \
  -e "s|@MIN_PORT@|$MIN_PORT|" \
  -e "s|@MAX_PORT@|$MAX_PORT|" \
  -e "s|@TOTAL_QUOTA@|$TOTAL_QUOTA|" \
  -e "s|@BPS_CAPACITY@|$BPS_CAPACITY|" \
  /etc/continoid-relay/turnserver.conf.template > /run/coturn/turnserver.conf
if [ -n "${LISTENING_IP:-}" ]; then
  echo "listening-ip=$LISTENING_IP" >> /run/coturn/turnserver.conf
  echo "relay-ip=$LISTENING_IP" >> /run/coturn/turnserver.conf
fi
# The relay's own public address stays allowed: two peers on the same relay reach each other through it, and the
# core asks permission for every relay in the pool, its own included (coturn has no exception for itself and fails
# the whole request). UDP services on the relay host are kept from relayed traffic by the host firewall instead
# (docs/connect-anywhere-deploy.md, "Relay host firewall"; security review 1.0, C4).
# Local tests only: let the relay reach its own tailnet address (relay to relay on one host).
if [ -n "${ALLOWED_PEER_IP:-}" ]; then
  echo "allowed-peer-ip=$ALLOWED_PEER_IP" >> /run/coturn/turnserver.conf
fi
unset TURN_SECRET
exec turnserver -c /run/coturn/turnserver.conf
