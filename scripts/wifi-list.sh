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
      printf 'Usage: wifi-list.sh [--connect --setup-ap LM1234] [--iface wlan0]\n'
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
curl -sS --max-time 10 \
  -u "user:${account_key}" \
  -H 'Accept: application/json' \
  "${LAMETRIC_SETUP_BASE_URL%/setup}/wifi/list" |
  jq 'sort_by(.strength) | reverse'
