#!/usr/bin/env bash
# ----------------------------------------------------------------------------
# Calls the store scheduler with a signed request (for your own Linux server / VPS).
#
#   APP_URL=https://paikaryshop.com CRON_SECRET=... ./call-scheduler.sh            # normal tick
#   APP_URL=... CRON_SECRET=... ./call-scheduler.sh marketing.campaigns            # run one job
#
# crontab example (every 5 minutes; keep the secret in a file only root can read):
#   */5 * * * * . /etc/store-scheduler.env && /opt/store/call-scheduler.sh >> /var/log/store-scheduler.log 2>&1
#
# Needs: bash, curl, openssl. Exit code 0 = success.
# ----------------------------------------------------------------------------
set -euo pipefail

: "${APP_URL:?Set APP_URL, e.g. https://paikaryshop.com}"
: "${CRON_SECRET:?Set CRON_SECRET (same value as on the store server)}"
[ "${#CRON_SECRET}" -ge 32 ] || { echo "CRON_SECRET must be at least 32 characters" >&2; exit 1; }

APP_URL="${APP_URL%/}"
JOB="${1:-}"
if [ -n "$JOB" ]; then
  [[ "$JOB" =~ ^[a-z0-9._-]{1,64}$ ]] || { echo "Invalid job key" >&2; exit 1; }
  PATH_PART="/api/cron/run/$JOB"
else
  PATH_PART="/api/cron/tick"
fi

TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

for ATTEMPT in 1 2 3; do
  TS=$(date +%s)
  NONCE=$(openssl rand -hex 16)
  SIG=$(printf '%s.%s.POST.%s' "$TS" "$NONCE" "$PATH_PART" | openssl dgst -sha256 -hmac "$CRON_SECRET" -hex | awk '{print $NF}')
  STATUS=$(curl -sS -o "$TMP" -w '%{http_code}' --max-time 70 -X POST \
    -H "X-Cron-Timestamp: $TS" -H "X-Cron-Nonce: $NONCE" -H "X-Cron-Signature: $SIG" \
    -H "X-Cron-Request-Id: host-$(hostname -s 2>/dev/null || echo server)-$TS" -H "User-Agent: store-scheduler/2.0" \
    "$APP_URL$PATH_PART" || echo "000")
  echo "$(date -u +%FT%TZ) attempt $ATTEMPT HTTP $STATUS $(head -c 300 "$TMP" 2>/dev/null || true)"
  case "$STATUS" in
    2??|409|423) exit 0 ;;          # done / already running / switched off
    401|404|503) exit 1 ;;          # configuration problem: retrying will not help
  esac
  sleep $((ATTEMPT * 10))
done
exit 1
