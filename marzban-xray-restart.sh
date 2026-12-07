#!/usr/bin/env bash
# marzban-xray-restart: restart the Marzban Xray core.
#
# The Telegram bot button runs, inside the live panel process:
#   config = xray.config.include_db_users()
#   xray.core.restart(config)
#   restart every connected node
#
# That cannot be done from a separate process: a new process would start a
# SECOND xray next to the running one and fight over the ports. This script
# mints a short-lived sudo JWT with the panel's own secret and calls the panel
# API, which performs exactly the steps above inside the process that owns xray.
#
# Modes:
#   marzban-xray-restart.sh              restart now (this is what cron calls)
#   marzban-xray-restart.sh --check      verify panel API and token, no restart
#
# Settings live in /etc/default/marzban-xray-restart (written by install.sh):
#   MARZBAN_CONTAINER   docker container name (default marzban-marzban-1)
#   MARZBAN_API_URL     panel base URL        (default https://127.0.0.1:8443)
#   MARZBAN_SUDO_USER   admin used to mint    (default: first sudo admin)
#   MARZBAN_RESTART_LOG log file              (default /var/log/marzban-xray-restart.log)

set -euo pipefail

DEFAULTS_FILE="${MARZBAN_RESTART_DEFAULTS:-/etc/default/marzban-xray-restart}"
if [[ -r "$DEFAULTS_FILE" ]]; then
    set +u
    # shellcheck disable=SC1090
    source "$DEFAULTS_FILE"
    set -u
fi

CONTAINER="${MARZBAN_CONTAINER:-marzban-marzban-1}"
BASE_URL="${MARZBAN_API_URL:-https://127.0.0.1:8443}"
SUDO_USER="${MARZBAN_SUDO_USER:-}"
LOG_FILE="${MARZBAN_RESTART_LOG:-/var/log/marzban-xray-restart.log}"

usage() {
    sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'
}

case "${1:-}" in
    --check) MODE="check" ;;
    --help|-h) usage; exit 0 ;;
    "") MODE="restart" ;;
    *) echo "unknown argument: $1 (try --help)" >&2; exit 2 ;;
esac

log() {
    printf '%s %s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')" "$*" >> "$LOG_FILE"
}

rotate_log() {
    if [[ -f "$LOG_FILE" ]] && [[ "$(stat -c %s "$LOG_FILE" 2>/dev/null || echo 0)" -gt 1048576 ]]; then
        tail -n 500 "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
    fi
}

# One run at a time, even if two cron entries fire together.
exec 9>"${MARZBAN_RESTART_LOCK:-/var/lock/marzban-xray-restart.lock}"
if ! flock -n 9; then
    exit 0
fi

if ! docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; then
    log "ERROR container $CONTAINER is not running"
    echo "container $CONTAINER is not running" >&2
    exit 1
fi

mint_token() {
    # The JWT is signed with the panel's own secret, so no admin password is
    # stored anywhere on disk.
    docker exec -i "$CONTAINER" python - "$SUDO_USER" <<'PY'
import sys

from app.db import GetDB, crud
from app.utils.jwt import create_admin_token

wanted = (sys.argv[1] if len(sys.argv) > 1 else "").strip()

with GetDB() as db:
    admins = crud.get_admins(db)

chosen = next((a for a in admins if a.username == wanted), None) if wanted else None
if chosen is None:
    chosen = next((a for a in admins if a.is_sudo), None)

if chosen is None or not chosen.is_sudo:
    sys.exit("no sudo admin found")

print(create_admin_token(chosen.username, is_sudo=True))
PY
}

api_call() {
    local method="$1" path="$2" body_file="$3"
    if [[ "$method" == "POST" ]]; then
        curl -sk --max-time 30 -o "$body_file" -w '%{http_code}' -X POST \
            -H "Authorization: Bearer $TOKEN" "$BASE_URL$path" || true
    else
        curl -sk --max-time 15 -o "$body_file" -w '%{http_code}' \
            -H "Authorization: Bearer $TOKEN" "$BASE_URL$path" || true
    fi
}

rotate_log

TOKEN="$(mint_token)" || { log "ERROR could not mint an API token"; exit 1; }
if [[ -z "$TOKEN" ]]; then
    log "ERROR empty API token"
    exit 1
fi

BODY="$(mktemp)"
trap 'rm -f "$BODY"' EXIT

if [[ "$MODE" == "check" ]]; then
    code="$(api_call GET /api/core "$BODY")"
    if [[ "$code" == "200" ]]; then
        echo "OK: $BASE_URL/api/core -> $(cat "$BODY")"
        exit 0
    fi
    echo "FAIL: $BASE_URL/api/core -> HTTP ${code:-000} $(cat "$BODY" 2>/dev/null)" >&2
    exit 1
fi

code="$(api_call POST /api/core/restart "$BODY")"
if [[ "$code" == "200" ]]; then
    log "OK restart via $BASE_URL/api/core/restart"
    exit 0
fi

log "ERROR restart via $BASE_URL/api/core/restart -> HTTP ${code:-000} $(cat "$BODY" 2>/dev/null)"
exit 1
