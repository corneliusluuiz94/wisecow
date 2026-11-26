#!/usr/bin/env bash
# Application health checker: reports UP or DOWN based on the HTTP status code.
# Usage: ./app_health_checker.sh <url> [interval_seconds]
# Set INSECURE=1 to accept self-signed certificates.
# Without an interval it checks once and exits 0 (UP) or 1 (DOWN).

URL="${1:-}"
INTERVAL="${2:-0}"
LOG_FILE=${LOG_FILE:-app_health.log}

if [ -z "$URL" ]; then
  echo "Usage: $0 <url> [interval_seconds]"
  exit 2
fi

CURL_OPTS="-s -o /dev/null -w %{http_code} --max-time 5"
[ "${INSECURE:-0}" = "1" ] && CURL_OPTS="$CURL_OPTS -k"

check() {
  local code status
  code=$(curl $CURL_OPTS "$URL" || true)
  if [[ "$code" =~ ^[23][0-9][0-9]$ ]]; then
    status="UP"
  else
    status="DOWN"
  fi
  echo "$(date '+%Y-%m-%d %H:%M:%S') $URL is $status (HTTP $code)" | tee -a "$LOG_FILE"
  [ "$status" = "UP" ]
}

if [ "$INTERVAL" -gt 0 ]; then
  while true; do check; sleep "$INTERVAL"; done
else
  check
fi