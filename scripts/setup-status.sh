#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lametric-common.sh"

connect=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --connect)
      connect=1
      shift
      ;;
    --setup-ap)
      LAMETRIC_SETUP_AP="${2:-}"
      shift 2
      ;;
    --iface)
      LAMETRIC_IFACE="${2:-}"
      shift 2
      ;;
    -h|--help)
      printf 'Usage: setup-status.sh [--connect --setup-ap LM1234] [--iface wlan0]\n'
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

need_common_tools
if [ "$connect" -eq 1 ]; then
  lametric_require_setup_ap
  lametric_connect_setup_ap
fi

account_key="$(lametric_account_api_key)"
body="$(lametric_setup_status "$account_key")"
code="$(printf '%s' "$body" | jq -r '.status_code // "unknown"')"
label="$(lametric_status_label "$code")"

printf '%s\n' "$body" | jq --arg label "$label" '. + {status_label:$label}'
