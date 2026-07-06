#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lametric-common.sh"

usage() {
  cat <<'EOF'
Usage: device-info.sh [options]

Options:
  --ip IP              Use this device IP instead of reading it from the cloud list.
  --serial SERIAL      Select a device by serial number in the cloud/developer pages.
  --name NAME          Select a device by display name in the cloud list.
  --base-url URL       Try this local API base URL first.
  -h, --help           Show this help.

Environment equivalents:
  LAMETRIC_DEVICE_IP
  LAMETRIC_DEVICE_SERIAL
  LAMETRIC_DEVICE_NAME
  LAMETRIC_DEVICE_BASE_URL
  LAMETRIC_DEVICE_API_KEY
  LAMETRIC_DEVICE_API_KEY_CMD
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --ip)
      LAMETRIC_DEVICE_IP="${2:-}"
      shift 2
      ;;
    --serial)
      LAMETRIC_DEVICE_SERIAL="${2:-}"
      shift 2
      ;;
    --name)
      LAMETRIC_DEVICE_NAME="${2:-}"
      shift 2
      ;;
    --base-url)
      LAMETRIC_DEVICE_BASE_URL="${2:-}"
      shift 2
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
need python3

info "Getting LaMetric account API key..."
account_key="$(lametric_account_api_key)"

info "Getting device IP from LaMetric cloud device list..."
device_ip="$(lametric_device_ip_from_cloud "$account_key")"
info "Device IP: ${device_ip}"

info "Getting device API key..."
device_key="$(lametric_device_api_key)"

candidates=()
if [ -n "${LAMETRIC_DEVICE_BASE_URL:-}" ]; then
  candidates+=("$LAMETRIC_DEVICE_BASE_URL")
fi
candidates+=(
  "http://${device_ip}:8080"
  "https://${device_ip}:4343"
  "http://${device_ip}"
  "https://${device_ip}"
)

for base in "${candidates[@]}"; do
  info "Trying ${base}/api/v2/device..."
  code="$(
    curl -k -sS --connect-timeout 5 --max-time 10 \
      -o /tmp/lametric-device-info.response \
      -w '%{http_code}' \
      -u "dev:${device_key}" \
      -H 'Accept: application/json' \
      "${base}/api/v2/device" || true
  )"

  if [ "$code" = "200" ]; then
    info "Authenticated local API base: ${base}"
    lametric_scrub_json < /tmp/lametric-device-info.response
    exit 0
  fi

  info "HTTP ${code}"
done

die "could not authenticate to local device API"
