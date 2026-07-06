#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lametric-common.sh"

usage() {
  cat <<'EOF'
Usage:
  provision.sh --setup-ap LM1234 --ssid WIFI_SSID [options]

Options:
  --restore-wifi NAME      NetworkManager connection to restore after setup.
  --iface IFACE            Wi-Fi interface to move onto the setup AP. Default: wlan0.
  --timezone TZ            Time zone sent to the clock. Default: system time zone.
  --locale LOCALE          Locale sent to the clock. Default: en_US.
  --no-restore             Do not disconnect from setup AP or reconnect another Wi-Fi.
  -h, --help               Show this help.

Environment equivalents:
  LAMETRIC_SETUP_AP
  LAMETRIC_WIFI_SSID
  LAMETRIC_WIFI_PASSWORD
  LAMETRIC_WIFI_PASSWORD_CMD
  LAMETRIC_ACCOUNT_EMAIL
  LAMETRIC_ACCOUNT_EMAIL_CMD
  LAMETRIC_ACCOUNT_PASSWORD
  LAMETRIC_ACCOUNT_PASSWORD_CMD
  LAMETRIC_ACCOUNT_API_KEY
  LAMETRIC_ACCOUNT_API_KEY_CMD
  LAMETRIC_RESTORE_WIFI_CONNECTION
  LAMETRIC_IFACE
  LAMETRIC_TZ
  LAMETRIC_LOCALE
EOF
}

restore=1
while [ "$#" -gt 0 ]; do
  case "$1" in
    --setup-ap)
      LAMETRIC_SETUP_AP="${2:-}"
      shift 2
      ;;
    --ssid)
      LAMETRIC_WIFI_SSID="${2:-}"
      shift 2
      ;;
    --restore-wifi)
      LAMETRIC_RESTORE_WIFI_CONNECTION="${2:-}"
      shift 2
      ;;
    --iface)
      LAMETRIC_IFACE="${2:-}"
      shift 2
      ;;
    --timezone)
      LAMETRIC_TZ="${2:-}"
      shift 2
      ;;
    --locale)
      LAMETRIC_LOCALE="${2:-}"
      shift 2
      ;;
    --no-restore)
      restore=0
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

need_common_tools
need nmcli
need ip
need date
lametric_require_setup_ap
lametric_require_wifi_config

if [ "$restore" -eq 1 ]; then
  trap 'lametric_restore_wifi' EXIT
fi

info "Loading account and Wi-Fi values..."
account_key="$(lametric_account_api_key)"
wifi_password="$(lametric_wifi_password)"
auth="user:${account_key}"

info "Connecting ${LAMETRIC_IFACE} to setup AP ${LAMETRIC_SETUP_AP}..."
lametric_connect_setup_ap

initial="$(lametric_setup_status "$account_key" 2>/dev/null || true)"
if [ -n "$initial" ] && printf '%s' "$initial" | jq -e . >/dev/null 2>&1; then
  code="$(printf '%s' "$initial" | jq -r '.status_code // "unknown"')"
  info "Initial setup status: ${code} ($(lametric_status_label "$code"))"
else
  die "setup API did not return JSON status"
fi

info "Calling setup ping (non-fatal if the device says Wrong state)..."
ping_code="$(
  curl -sS --max-time 8 -o /tmp/lametric-setup-ping.response -w '%{http_code}' \
    -u "$auth" \
    -H 'Content-Type: application/json' \
    -X POST --data '' \
    "${LAMETRIC_SETUP_BASE_URL}/setup/ping" || true
)"
info "setup/ping HTTP ${ping_code}"

offset_ms="$(lametric_timezone_offset_ms)"
account_json="$(
  jq -nc \
    --arg api_key "$account_key" \
    --arg time "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" \
    --arg locale "$LAMETRIC_LOCALE" \
    --arg tzid "$LAMETRIC_TZ" \
    --argjson offset "$offset_ms" \
    '{api_key:$api_key, time:$time, locale:$locale, time_zone_id:$tzid, time_zone_offset:$offset}'
)"

info "Sending setup account payload to /setup/account..."
account_code="$(
  curl -sS --max-time 10 -o /tmp/lametric-setup-account.response -w '%{http_code}' \
    -u "$auth" \
    -H 'Content-Type: application/json' \
    -X PUT --data "$account_json" \
    "${LAMETRIC_SETUP_BASE_URL}/setup/account" || true
)"
info "setup/account HTTP ${account_code}"
case "$account_code" in
  200|204) ;;
  *) die "setup/account failed with HTTP ${account_code}" ;;
esac

wifi_json="$(
  jq -nc \
    --arg essid "$LAMETRIC_WIFI_SSID" \
    --arg encryption "$LAMETRIC_WIFI_ENCRYPTION" \
    --arg password "$wifi_password" \
    --argjson hidden "$LAMETRIC_WIFI_HIDDEN" \
    '{mode:"dhcp", essid:$essid, hidden:$hidden, encryption:$encryption, password:$password}'
)"

info "Sending Wi-Fi setup for SSID ${LAMETRIC_WIFI_SSID}..."
wifi_code="$(
  curl -sS --max-time 10 -o /tmp/lametric-setup-wifi.response -w '%{http_code}' \
    -u "$auth" \
    -H 'Content-Type: application/json' \
    -X PUT --data "$wifi_json" \
    "${LAMETRIC_SETUP_BASE_URL}/setup/wifi" || true
)"
info "setup/wifi HTTP ${wifi_code}"
case "$wifi_code" in
  200|204) ;;
  *) die "setup/wifi failed with HTTP ${wifi_code}" ;;
esac

info "Polling setup status..."
last="no status observed"
success=0
for i in $(seq 1 45); do
  body="$(lametric_setup_status "$account_key" 2>/dev/null || true)"
  if [ -n "$body" ] && printf '%s' "$body" | jq -e . >/dev/null 2>&1; then
    code="$(printf '%s' "$body" | jq -r '.status_code // "unknown"')"
    desc="$(printf '%s' "$body" | jq -r '.status_description // ""')"
    label="$(lametric_status_label "$code")"
    last="code=${code} label=${label} desc=${desc}"
    info "poll ${i}: ${last}"
    case "$code" in
      2|3)
        success=1
        break
        ;;
      10|11|12|20|30|31|32)
        break
        ;;
    esac
  else
    last="no response"
    info "poll ${i}: ${last}"
  fi
  sleep 3
done

info "Final observed setup status: ${last}"
[ "$success" -eq 1 ] || die "provisioning did not reach CONNECTED/REGISTERED"

info "Sending final setup confirm (non-fatal if the setup AP has already gone away)..."
confirm_code="$(
  curl -sS --max-time 10 -o /tmp/lametric-setup-confirm.response -w '%{http_code}' \
    -u "$auth" \
    -H 'Content-Type: application/json' \
    -X PUT --data '' \
    "${LAMETRIC_SETUP_BASE_URL}/setup/confirm" || true
)"
info "setup/confirm HTTP ${confirm_code}"

info "Provisioning flow completed."
