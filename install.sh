#!/usr/bin/env bash
# Interactive installer for marzban-xray-restart.
#
#   bash install.sh
#   bash install.sh --interval 3h --yes
#   curl -fsSL https://raw.githubusercontent.com/mashkouk/marzban-xray-restart/main/install.sh | bash
#
# It installs:
#   /usr/local/bin/marzban-xray-restart.sh
#   /etc/default/marzban-xray-restart
#   /etc/cron.d/marzban-xray-restart   (a one-minute tick; the interval is
#                                       checked inside the script, so values
#                                       like 40m work exactly)

set -euo pipefail

REPO="${MARZBAN_RESTART_REPO:-mashkouk/marzban-xray-restart}"
BRANCH="${MARZBAN_RESTART_BRANCH:-main}"
RAW_URL="https://raw.githubusercontent.com/${REPO}/${BRANCH}"

BIN=/usr/local/bin/marzban-xray-restart.sh
DEFAULTS=/etc/default/marzban-xray-restart
CRON_FILE=/etc/cron.d/marzban-xray-restart
STATE_DIR=/var/lib/marzban-xray-restart
LOG_FILE=/var/log/marzban-xray-restart.log

INTERVAL=""
CONTAINER="${MARZBAN_CONTAINER:-}"
API_URL="${MARZBAN_API_URL:-}"
ASSUME_YES=0

die() { echo "error: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        -i|--interval) INTERVAL="${2:-}"; shift 2 ;;
        -c|--container) CONTAINER="${2:-}"; shift 2 ;;
        -u|--api-url) API_URL="${2:-}"; shift 2 ;;
        -y|--yes) ASSUME_YES=1; shift ;;
        -h|--help)
            sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

[[ "${EUID}" -eq 0 ]] || die "run as root (sudo bash install.sh)"
command -v docker >/dev/null 2>&1 || die "docker is required"
command -v curl >/dev/null 2>&1 || die "curl is required"
command -v flock >/dev/null 2>&1 || die "flock is required (util-linux)"

# ---------------------------------------------------------------- interval ---
validate_interval() {
    local value="$1"
    [[ "$value" =~ ^([0-9]+)([mhd])$ ]] || return 1
    local number="${BASH_REMATCH[1]}" unit="${BASH_REMATCH[2]}" seconds
    case "$unit" in
        m) seconds=$((number * 60)) ;;
        h) seconds=$((number * 3600)) ;;
        d) seconds=$((number * 86400)) ;;
    esac
    (( seconds >= 300 )) || return 1     # never more often than every 5 minutes
    (( seconds <= 604800 )) || return 1  # and never less than once a week
    echo "$seconds"
}

while true; do
    if [[ -z "$INTERVAL" ]]; then
        if [[ -t 0 ]]; then
            printf 'Restart interval (e.g. 40m or 3h): '
            read -r INTERVAL
        else
            die "--interval is required when the installer is not run interactively"
        fi
    fi
    INTERVAL="$(echo "$INTERVAL" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
    if INTERVAL_SECONDS="$(validate_interval "$INTERVAL")"; then
        break
    fi
    if [[ -t 0 ]]; then
        echo "invalid interval '$INTERVAL': use m, h or d, between 5m and 7d (e.g. 40m, 3h)."
        INTERVAL=""
    else
        die "invalid interval '$INTERVAL': use m, h or d, between 5m and 7d (e.g. 40m, 3h)"
    fi
done

# ---------------------------------------------------------------- container --
if [[ -z "$CONTAINER" ]]; then
    CONTAINER="$(docker ps --filter 'label=com.docker.compose.service=marzban' --format '{{.Names}}' 2>/dev/null | head -n1 || true)"
fi
if [[ -z "$CONTAINER" ]]; then
    CONTAINER="$(docker ps --format '{{.Names}}' 2>/dev/null | grep -Ex 'marzban-marzban-1|marzban' | head -n1 || true)"
fi
CONTAINER="${CONTAINER:-marzban-marzban-1}"

if ! docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; then
    die "container '$CONTAINER' is not running; pass --container NAME"
fi

# ---------------------------------------------------------------------- api --
ENV_FILE="${MARZBAN_ENV_FILE:-/opt/marzban/.env}"
env_get() {
    [[ -r "$ENV_FILE" ]] || return 0
    sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$ENV_FILE" | tail -n1 | tr -d '\r' |
        sed -E 's/^"(.*)"$/\1/; s/^'\''(.*)'\''$/\1/'
}

if [[ -z "$API_URL" ]]; then
    port="$(env_get UVICORN_PORT)"; port="${port:-8000}"
    cert="$(env_get UVICORN_SSL_CERTFILE)"
    scheme=http
    [[ -n "$cert" ]] && scheme=https
    API_URL="$scheme://127.0.0.1:${port}"
fi

api_code="$(curl -sk --max-time 5 -o /dev/null -w '%{http_code}' "$API_URL/api/core" 2>/dev/null || echo 000)"
case "$api_code" in
    200|401|403) ;;
    000) die "cannot reach the panel at $API_URL/api/core; pass --api-url URL" ;;
    *) echo "warning: $API_URL/api/core answered HTTP $api_code; continuing" ;;
esac

echo
echo "  interval : $INTERVAL (checked every minute by one cron entry)"
echo "  container: $CONTAINER"
echo "  panel    : $API_URL"
echo

if [[ $ASSUME_YES -eq 0 && -t 0 ]]; then
    printf 'Install with these settings? [Y/n] '
    read -r answer
    case "${answer:-y}" in
        y|Y|yes|YES) ;;
        *) echo "cancelled."; exit 1 ;;
    esac
fi

# ------------------------------------------------------------------- install --
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" >/dev/null 2>&1 && pwd || true)"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

if [[ -n "$script_dir" && -f "$script_dir/marzban-xray-restart.sh" ]]; then
    install -m 755 "$script_dir/marzban-xray-restart.sh" "$BIN"
else
    curl -fsSL "$RAW_URL/marzban-xray-restart.sh" -o "$tmp"
    install -m 755 "$tmp" "$BIN"
fi

cat > "$DEFAULTS" <<EOF
# marzban-xray-restart settings (written by install.sh)
INTERVAL="$INTERVAL"
MARZBAN_CONTAINER="$CONTAINER"
MARZBAN_API_URL="$API_URL"
#MARZBAN_SUDO_USER=panahi
EOF
chmod 644 "$DEFAULTS"

cat > "$CRON_FILE" <<EOF
# marzban-xray-restart: the script itself decides when the interval is due,
# so cron ticks every minute and values like 40m stay exact.
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
* * * * * root $BIN --tick
EOF
chmod 644 "$CRON_FILE"

install -d -m 755 "$STATE_DIR"
date +%s > "$STATE_DIR/last-run"

if ! systemctl is-active --quiet cron 2>/dev/null && ! systemctl is-active --quiet crond 2>/dev/null; then
    systemctl start cron 2>/dev/null || systemctl start crond 2>/dev/null || true
fi

echo "installed. checking the panel API..."
if "$BIN" --check; then
    next="$(date -d "+${INTERVAL_SECONDS} seconds" '+%Y-%m-%d %H:%M:%S %Z')"
    cat <<EOF

Done.
  first scheduled restart: after $INTERVAL (about $next)
  run now:                 $BIN
  verify only:             $BIN --check
  log:                     $LOG_FILE
  change interval:         edit $DEFAULTS or re-run install.sh

EOF
else
    echo
    echo "warning: the API check failed, but the files are installed."
    echo "check the panel and the log: $LOG_FILE" >&2
    exit 1
fi
