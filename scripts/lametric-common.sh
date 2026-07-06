#!/usr/bin/env bash
# Shared helpers for LaMetric TIME setup scripts.

set -euo pipefail

LAMETRIC_ACCOUNT_EMAIL="${LAMETRIC_ACCOUNT_EMAIL:-}"
LAMETRIC_ACCOUNT_PASSWORD="${LAMETRIC_ACCOUNT_PASSWORD:-}"
LAMETRIC_ACCOUNT_API_KEY="${LAMETRIC_ACCOUNT_API_KEY:-}"
LAMETRIC_ACCOUNT_EMAIL_CMD="${LAMETRIC_ACCOUNT_EMAIL_CMD:-}"
LAMETRIC_ACCOUNT_PASSWORD_CMD="${LAMETRIC_ACCOUNT_PASSWORD_CMD:-}"
LAMETRIC_ACCOUNT_API_KEY_CMD="${LAMETRIC_ACCOUNT_API_KEY_CMD:-}"

LAMETRIC_WIFI_PASSWORD="${LAMETRIC_WIFI_PASSWORD:-}"
LAMETRIC_WIFI_PASSWORD_CMD="${LAMETRIC_WIFI_PASSWORD_CMD:-}"

LAMETRIC_DEVICE_API_KEY="${LAMETRIC_DEVICE_API_KEY:-}"
LAMETRIC_DEVICE_API_KEY_CMD="${LAMETRIC_DEVICE_API_KEY_CMD:-}"

LAMETRIC_IFACE="${LAMETRIC_IFACE:-wlan0}"
LAMETRIC_SETUP_AP="${LAMETRIC_SETUP_AP:-}"
LAMETRIC_SETUP_BASE_URL="${LAMETRIC_SETUP_BASE_URL:-http://172.18.17.1/api/v1}"
LAMETRIC_SETUP_SUBNET_REGEX="${LAMETRIC_SETUP_SUBNET_REGEX:-172\\.18\\.17\\.}"

LAMETRIC_WIFI_SSID="${LAMETRIC_WIFI_SSID:-}"
LAMETRIC_WIFI_ENCRYPTION="${LAMETRIC_WIFI_ENCRYPTION:-WPA}"
LAMETRIC_WIFI_HIDDEN="${LAMETRIC_WIFI_HIDDEN:-false}"

LAMETRIC_RESTORE_WIFI_CONNECTION="${LAMETRIC_RESTORE_WIFI_CONNECTION:-}"
LAMETRIC_TZ="${LAMETRIC_TZ:-$(timedatectl show -p Timezone --value 2>/dev/null || printf UTC)}"
LAMETRIC_LOCALE="${LAMETRIC_LOCALE:-en_US}"

LAMETRIC_DEVICE_NAME="${LAMETRIC_DEVICE_NAME:-}"
LAMETRIC_DEVICE_SERIAL="${LAMETRIC_DEVICE_SERIAL:-}"
LAMETRIC_DEVELOPER_BASE="${LAMETRIC_DEVELOPER_BASE:-https://developer.lametric.com}"

info() {
  printf '%s\n' "$*"
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

need() {
  command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

need_common_tools() {
  need curl
  need jq
  need rg
}

value_from_var_or_cmd() {
  local var_name="$1"
  local cmd_name="$2"
  local label="$3"
  local value="${!var_name:-}"
  local cmd="${!cmd_name:-}"

  if [ -n "$value" ]; then
    printf '%s\n' "$value"
    return 0
  fi

  if [ -n "$cmd" ]; then
    bash -c "$cmd"
    return 0
  fi

  die "set ${var_name} or ${cmd_name} (${label})"
}

lametric_require_setup_ap() {
  [ -n "$LAMETRIC_SETUP_AP" ] ||
    die "set LAMETRIC_SETUP_AP or pass --setup-ap with the clock setup SSID, for example LM1234"
}

lametric_require_wifi_config() {
  [ -n "$LAMETRIC_WIFI_SSID" ] ||
    die "set LAMETRIC_WIFI_SSID or pass --ssid with the target Wi-Fi SSID"
}

lametric_account_email() {
  value_from_var_or_cmd LAMETRIC_ACCOUNT_EMAIL LAMETRIC_ACCOUNT_EMAIL_CMD "LaMetric account email"
}

lametric_account_password() {
  value_from_var_or_cmd LAMETRIC_ACCOUNT_PASSWORD LAMETRIC_ACCOUNT_PASSWORD_CMD "LaMetric account password"
}

lametric_account_api_key() {
  need_common_tools

  if [ -n "$LAMETRIC_ACCOUNT_API_KEY" ] || [ -n "$LAMETRIC_ACCOUNT_API_KEY_CMD" ]; then
    value_from_var_or_cmd LAMETRIC_ACCOUNT_API_KEY LAMETRIC_ACCOUNT_API_KEY_CMD "LaMetric account API key"
    return 0
  fi

  local email password response key
  email="$(lametric_account_email)"
  password="$(lametric_account_password)"

  response="$(
    curl -sS --max-time 15 \
      -H 'Accept: application/json' \
      -H 'Content-Type: application/x-www-form-urlencoded' \
      --data-urlencode "email=${email}" \
      --data-urlencode "password=${password}" \
      "${LAMETRIC_DEVELOPER_BASE}/api/v1/user/login"
  )"

  key="$(printf '%s' "$response" | jq -r '.api_key // empty')"
  if [ -z "$key" ] || [ "${#key}" -lt 32 ]; then
    die "LaMetric account API key was not returned"
  fi
  printf '%s\n' "$key"
}

lametric_wifi_password() {
  lametric_require_wifi_config
  value_from_var_or_cmd LAMETRIC_WIFI_PASSWORD LAMETRIC_WIFI_PASSWORD_CMD "target Wi-Fi password"
}

lametric_connect_setup_ap() {
  need nmcli
  need ip
  need rg
  lametric_require_setup_ap

  if ip -4 addr show "$LAMETRIC_IFACE" 2>/dev/null | rg -q "$LAMETRIC_SETUP_SUBNET_REGEX"; then
    return 0
  fi

  nmcli connection delete "$LAMETRIC_SETUP_AP" >/dev/null 2>&1 || true
  nmcli --wait 30 device wifi connect "$LAMETRIC_SETUP_AP" ifname "$LAMETRIC_IFACE" name "$LAMETRIC_SETUP_AP" >/dev/null
  sleep 1

  ip -4 addr show "$LAMETRIC_IFACE" 2>/dev/null | rg -q "$LAMETRIC_SETUP_SUBNET_REGEX" ||
    die "${LAMETRIC_IFACE} did not get a setup AP address"
}

lametric_restore_wifi() {
  need nmcli

  if [ -n "$LAMETRIC_SETUP_AP" ]; then
    nmcli connection down "$LAMETRIC_SETUP_AP" >/dev/null 2>&1 || true
    nmcli connection delete "$LAMETRIC_SETUP_AP" >/dev/null 2>&1 || true
  fi

  if [ -n "$LAMETRIC_RESTORE_WIFI_CONNECTION" ]; then
    nmcli --wait 20 connection up "$LAMETRIC_RESTORE_WIFI_CONNECTION" ifname "$LAMETRIC_IFACE" >/dev/null 2>&1 || true
  fi
}

lametric_status_label() {
  case "$1" in
    0) printf 'NOT_CONNECTING' ;;
    1) printf 'CONNECTING' ;;
    2) printf 'CONNECTED' ;;
    3) printf 'REGISTERED' ;;
    10) printf 'INVALID_WIFI_CREDENTIALS' ;;
    11) printf 'FAILED_TO_OBTAIN_IP' ;;
    12) printf 'UNKNOWN_WIFI_ERROR' ;;
    20) printf 'NO_INTERNET' ;;
    30) printf 'SERVER_ERROR' ;;
    31) printf 'AUTH_SERVER_ERROR' ;;
    32) printf 'SSL_ERROR' ;;
    *) printf 'UNKNOWN' ;;
  esac
}

lametric_setup_status() {
  local account_key="$1"
  curl -sS --max-time 6 -u "user:${account_key}" "${LAMETRIC_SETUP_BASE_URL}/setup/status"
}

lametric_timezone_offset_ms() {
  local raw sign hours minutes offset
  raw="$(TZ="$LAMETRIC_TZ" date +%z)"
  sign="${raw%????}"
  hours="${raw#?}"
  hours="${hours%??}"
  minutes="${raw#???}"
  offset=$(( (10#$hours * 3600 + 10#$minutes * 60) * 1000 ))
  if [ "$sign" = "-" ]; then
    offset=$(( -offset ))
  fi
  printf '%s\n' "$offset"
}

lametric_cloud_devices() {
  local account_key="$1"
  curl -sS --max-time 15 \
    -u "user:${account_key}" \
    -H 'Accept: application/json' \
    "${LAMETRIC_DEVELOPER_BASE}/api/v1/devices"
}

lametric_device_ip_from_cloud() {
  local account_key="$1"
  local devices ip

  if [ -n "${LAMETRIC_DEVICE_IP:-}" ]; then
    printf '%s\n' "$LAMETRIC_DEVICE_IP"
    return 0
  fi

  devices="$(lametric_cloud_devices "$account_key")"
  ip="$(
    printf '%s' "$devices" |
      jq -r --arg serial "$LAMETRIC_DEVICE_SERIAL" --arg name "$LAMETRIC_DEVICE_NAME" '
        [
          .[] |
          select(($serial == "" or .sn == $serial) and ($name == "" or .name == $name))
        ][0].internal_ip // empty
      '
  )"

  [ -n "$ip" ] || die "could not find device IP in LaMetric cloud device list"
  printf '%s\n' "$ip"
}

lametric_device_api_key() {
  need_common_tools
  need python3

  if [ -n "$LAMETRIC_DEVICE_API_KEY" ] || [ -n "$LAMETRIC_DEVICE_API_KEY_CMD" ]; then
    value_from_var_or_cmd LAMETRIC_DEVICE_API_KEY LAMETRIC_DEVICE_API_KEY_CMD "LaMetric device API key"
    return 0
  fi

  local email password tmp cookie login_html after_login_html devices_html key
  email="$(lametric_account_email)"
  password="$(lametric_account_password)"

  tmp="$(mktemp -d)"
  cookie="${tmp}/cookies.txt"
  login_html="${tmp}/login.html"
  after_login_html="${tmp}/after-login.html"
  devices_html="${tmp}/devices.html"

  curl -sS -L -c "$cookie" -b "$cookie" "${LAMETRIC_DEVELOPER_BASE}/login" -o "$login_html" ||
    { rm -rf "$tmp"; die "failed to load LaMetric login page"; }
  curl -sS -L -c "$cookie" -b "$cookie" \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode "email=${email}" \
    --data-urlencode "password=${password}" \
    "${LAMETRIC_DEVELOPER_BASE}/login" -o "$after_login_html" ||
    { rm -rf "$tmp"; die "failed to log into LaMetric developer page"; }
  curl -sS -L -c "$cookie" -b "$cookie" "${LAMETRIC_DEVELOPER_BASE}/user/devices" -o "$devices_html" ||
    { rm -rf "$tmp"; die "failed to fetch LaMetric devices page"; }

  key="$(
    python3 - "$LAMETRIC_DEVICE_SERIAL" "$devices_html" <<'PY'
import re
import sys

serial = sys.argv[1]
path = sys.argv[2]
html = open(path, encoding="utf-8", errors="replace").read()

rows = re.findall(r"<tr\b.*?</tr>", html, flags=re.I | re.S)
if serial:
    for row in rows:
        if serial in row:
            match = re.search(r"[A-Fa-f0-9]{64}", row)
            if match:
                print(match.group(0))
                raise SystemExit(0)

match = re.search(r"[A-Fa-f0-9]{64}", html)
if match:
    print(match.group(0))
    raise SystemExit(0)

raise SystemExit(1)
PY
  )" || { rm -rf "$tmp"; die "could not parse device API key from developer page"; }

  rm -rf "$tmp"
  [ -n "$key" ] || die "empty device API key"
  printf '%s\n' "$key"
}

lametric_scrub_json() {
  jq -r '
    def scrub:
      if type == "object" then
        with_entries(
          if (.key | test("key|token|secret|password|auth"; "i")) then
            .value = "[redacted]"
          else
            .value = (.value | scrub)
          end
        )
      elif type == "array" then
        map(scrub)
      else
        .
      end;
    scrub
  '
}

