#!/usr/bin/env bash
# Cloudflare DDNS updater: keep one A record pointed at this host's
# current public IPv4 address. Updates only when the address changed.
#
# Configuration (environment variables):
#   CF_API_TOKEN   Cloudflare API token, scoped to ONE zone with
#                  "Zone.DNS Edit" permission only. Never use the
#                  Global API Key for this. Required.
#   CF_ZONE_ID     Zone ID of the domain (Cloudflare dashboard ->
#                  domain -> Overview -> API section).
#   CF_RECORD_ID   DNS record ID of the A record to maintain.
#   CF_RECORD_NAME Full record name, e.g. home.example.com.
#   CF_TTL         TTL in seconds, default 120 (or 1 for "auto").
#   CF_PROXIED     true/false, default false. Keep false for DDNS
#                  records you connect to directly (SSH, VPN, NAS).
#
# Usage:
#   CF_API_TOKEN=... CF_ZONE_ID=... CF_RECORD_ID=... \
#   CF_RECORD_NAME=home.example.com bash ddns.sh [--dry-run]
#
# Exit codes: 0 = up to date or updated, 1 = error.
set -euo pipefail

DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1

: "${CF_API_TOKEN:?set CF_API_TOKEN (single-zone DNS Edit token)}"
: "${CF_ZONE_ID:?set CF_ZONE_ID}"
: "${CF_RECORD_ID:?set CF_RECORD_ID}"
: "${CF_RECORD_NAME:?set CF_RECORD_NAME, e.g. home.example.com}"
CF_TTL="${CF_TTL:-120}"
CF_PROXIED="${CF_PROXIED:-false}"

API="https://api.cloudflare.com/client/v4/zones/${CF_ZONE_ID}/dns_records/${CF_RECORD_ID}"

# --- 1. current public IP, with fallbacks ----------------------------------
# Several independent echo services: one being down (or lying) must not
# take the updater with it. First answer that looks like an IPv4 wins.
public_ip() {
  local url ip
  for url in \
    "https://api.ipify.org" \
    "https://ifconfig.me/ip" \
    "https://icanhazip.com" \
    "https://checkip.amazonaws.com"; do
    ip="$(curl -fsS --max-time 5 "$url" 2>/dev/null | tr -d '[:space:]' || true)"
    if printf '%s' "$ip" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; then
      printf '%s' "$ip"
      return 0
    fi
  done
  return 1
}

CURRENT_IP="$(public_ip)" || {
  echo "ERROR: could not determine public IP from any source." >&2
  exit 1
}

# --- 2. what Cloudflare currently has --------------------------------------
# Minimal JSON field extraction; the API response shape is stable and
# this avoids a jq dependency on small hosts.
json_field() {
  printf '%s' "$1" | grep -o "\"$2\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" \
    | head -n1 | sed 's/.*:[[:space:]]*"//; s/"$//'
}

RECORD_JSON="$(curl -fsS --max-time 10 "$API" \
  -H "Authorization: Bearer ${CF_API_TOKEN}" \
  -H "Content-Type: application/json")" || {
  echo "ERROR: failed to read current DNS record (check token/IDs)." >&2
  exit 1
}

DNS_IP="$(json_field "$RECORD_JSON" "content")"
if [ -z "$DNS_IP" ]; then
  echo "ERROR: could not parse current record content." >&2
  exit 1
fi

# --- 3. update only on change ----------------------------------------------
if [ "$CURRENT_IP" = "$DNS_IP" ]; then
  echo "OK: ${CF_RECORD_NAME} already ${CURRENT_IP}, nothing to do."
  exit 0
fi

echo "CHANGE: ${CF_RECORD_NAME} ${DNS_IP} -> ${CURRENT_IP}"
if [ "$DRY_RUN" -eq 1 ]; then
  echo "DRY-RUN: not sending the update."
  exit 0
fi

PAYLOAD="{\"type\":\"A\",\"name\":\"${CF_RECORD_NAME}\",\"content\":\"${CURRENT_IP}\",\"ttl\":${CF_TTL},\"proxied\":${CF_PROXIED}}"

RESPONSE="$(curl -fsS --max-time 10 -X PATCH "$API" \
  -H "Authorization: Bearer ${CF_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data "$PAYLOAD")" || {
  echo "ERROR: PATCH request failed." >&2
  exit 1
}

if printf '%s' "$RESPONSE" | grep -q '"success"[[:space:]]*:[[:space:]]*true'; then
  echo "OK: ${CF_RECORD_NAME} updated to ${CURRENT_IP} (ttl=${CF_TTL}, proxied=${CF_PROXIED})."
else
  echo "ERROR: Cloudflare rejected the update: ${RESPONSE}" >&2
  exit 1
fi
