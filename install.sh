#!/usr/bin/env bash
# Interactive installer for marzban-xray-restart.
#
#   bash install.sh
#   bash install.sh --hours 3 --yes
#   bash install.sh --hours 3 --minute 15 --yes
#   bash install.sh --hour-interval 3 --print-cron
#   curl -fsSL https://raw.githubusercontent.com/mashkouk/marzban-xray-restart/main/install.sh | bash
#
# It asks how many hours between restarts and writes a normal cron schedule:
#   1h  -> 0 * * * *
#   3h  -> 0 */3 * * *
#   24h -> 0 0 * * *
#
# Installed files:
#   /usr/local/bin/marzban-xray-restart.sh
#   /usr/local/bin/marzban-xray-restart-uninstall.sh
#   /etc/default/marzban-xray-restart
#   /etc/cron.d/marzban-xray-restart

set -euo pipefail

REPO="${MARZBAN_RESTART_REPO:-mashkouk/marzban-xray-restart}"
BRANCH="${MARZBAN_RESTART_BRANCH:-main}"
RAW_URL="https://raw.githubusercontent.com/${REPO}/${BRANCH}"

BIN=/usr/local/bin/marzban-xray-restart.sh
UNINSTALL_BIN=/usr/local/bin/marzban-xray-restart-uninstall.sh
DEFAULTS=/etc/default/marzban-xray-restart
CRON_FILE=/etc/cron.d/marzban-xray-restart
LOG_FILE=/var/log/marzban-xray-restart.log

HOURS=""
MINUTE=0
CONTAINER="${MARZBAN_CONTAINER:-}"
API_URL="${MARZBAN_API_URL:-}"
ASSUME_YES=0
PRINT_CRON=0

die() { echo "error: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        -H|--hours|--hour-interval|-i|--interval) HOURS="${2:-}"; shift 2 ;;
        -m|--minute) MINUTE="${2:-}"; shift 2 ;;
        -c|--container) CONTAINER="${2:-}"; shift 2 ;;
        -u|--api-url) API_URL="${2:-}"; shift 2 ;;
        -y|--yes) ASSUME_YES=1; shift ;;
        --print-cron) PRINT_CRON=1; shift ;;
        -h|--help)
            sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *) die "unknown argument: $1 (try --help)" ;;
    esac
done

ALLOWED_HOURS="1 2 3 4 6 8 12 24"

# Classic cron cannot repeat every N hours exactly unless N divides 24.
hours_supported() {
    case " $ALLOWED_HOURS " in
        *" $1 "*) return 0 ;;
        *) return 1 ;;
    esac
}

cron_for_hours() {
    local hours="$1" minute="$2"
    case "$hours" in
        1)  echo "$minute * * * *" ;;
        24) echo "$minute 0 * * *" ;;
        *)  echo "$minute */$hours * * *" ;;
    esac
}

parse_hours() {
    local value="$1"
    value="$(echo "$value" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
    [[ "$value" =~ ^([0-9]+)h?$ ]] || return 1
    echo "${BASH_REMATCH[1]}"
}

while true; do
    if [[ -z "$HOURS" ]]; then
        if [[ -t 0 ]]; then
            printf 'Restart every how many hours? (1, 2, 3, 4, 6, 8, 12, 24): '
            read -r HOURS
        else
            die "--hours is required when the installer is not run interactively"
        fi
    fi

    if ! PARSED="$(parse_hours "$HOURS")"; then
        if [[ -t 0 ]]; then
            echo "invalid value '$HOURS': enter a number of hours, e.g. 3 or 6."
            HOURS=""
            continue
        fi
        die "invalid value '$HOURS': enter a number of hours, e.g. 3 or 6"
    fi

    if ! hours_supported "$PARSED"; then
        if [[ -t 0 ]]; then
            echo "'${PARSED}h' is not an exact cron hour interval."
            echo "choose one of: $ALLOWED_HOURS"
            HOURS=""
            continue
        fi
        die "'${PARSED}h' is not an exact cron hour interval; choose one of: $ALLOWED_HOURS"
    fi

    HOURS="$PARSED"
    break
done

if [[ ! "$MINUTE" =~ ^[0-9]+$ ]]; then
    die "invalid minute '$MINUTE': use 0 to 59"
fi
MINUTE=$((10#$MINUTE))
if (( MINUTE < 0 || MINUTE > 59 )); then
    die "invalid minute '$MINUTE': use 0 to 59"
fi

SCHEDULE="$(cron_for_hours "$HOURS" "$MINUTE")"

if [[ $PRINT_CRON -eq 1 ]]; then
    echo "$SCHEDULE"
    exit 0
fi

[[ "${EUID}" -eq 0 ]] || die "run as root (sudo bash install.sh)"
command -v docker >/dev/null 2>&1 || die "docker is required"
command -v curl >/dev/null 2>&1 || die "curl is required"
command -v flock >/dev/null 2>&1 || die "flock is required (util-linux)"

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
echo "  interval : every $HOURS hour(s)"
echo "  schedule : $SCHEDULE  (minute $MINUTE of the hour)"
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

if [[ -n "$script_dir" && -f "$script_dir/uninstall.sh" ]]; then
    install -m 755 "$script_dir/uninstall.sh" "$UNINSTALL_BIN"
else
    curl -fsSL "$RAW_URL/uninstall.sh" -o "$tmp"
    install -m 755 "$tmp" "$UNINSTALL_BIN"
fi

cat > "$DEFAULTS" <<EOF
# marzban-xray-restart settings (written by install.sh)
INTERVAL="${HOURS}h"
MINUTE="$MINUTE"
MARZBAN_CONTAINER="$CONTAINER"
MARZBAN_API_URL="$API_URL"
#MARZBAN_SUDO_USER=panahi
EOF
chmod 644 "$DEFAULTS"

cat > "$CRON_FILE" <<EOF
# marzban-xray-restart: every ${HOURS}h at minute ${MINUTE}
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
$SCHEDULE root $BIN
EOF
chmod 644 "$CRON_FILE"

# older versions used a tick state directory
rm -rf /var/lib/marzban-xray-restart

if ! systemctl is-active --quiet cron 2>/dev/null && ! systemctl is-active --quiet crond 2>/dev/null; then
    systemctl start cron 2>/dev/null || systemctl start crond 2>/dev/null || true
fi

echo "installed. checking the panel API..."
if "$BIN" --check; then
    cat <<EOF

Done.
  schedule now active in $CRON_FILE
  see schedule:  cat $CRON_FILE
  restart now:   $BIN
  test only:     $BIN --check
  see log:       tail -n 20 $LOG_FILE
  remove:        $UNINSTALL_BIN
  change hours:  re-run install.sh with --hours N

EOF
else
    echo
    echo "warning: the API check failed, but the files are installed."
    echo "check the panel and the log: $LOG_FILE" >&2
    exit 1
fi
