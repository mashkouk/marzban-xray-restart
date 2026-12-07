#!/usr/bin/env bash
# Interactive installer for marzban-xray-restart.
#
#   bash install.sh
#   bash install.sh --interval 3h --yes
#   bash install.sh --interval 40m --print-cron
#   curl -fsSL https://raw.githubusercontent.com/mashkouk/marzban-xray-restart/main/install.sh | bash
#
# It writes a normal cron schedule, for example:
#   0 */3 * * *            every 3 hours
#   0,30 * * * *           every 30 minutes
#   0,40 0-23/2 * * *      every 40 minutes (second line completes the cycle)
#
# Installed files:
#   /usr/local/bin/marzban-xray-restart.sh
#   /etc/default/marzban-xray-restart
#   /etc/cron.d/marzban-xray-restart

set -euo pipefail

REPO="${MARZBAN_RESTART_REPO:-mashkouk/marzban-xray-restart}"
BRANCH="${MARZBAN_RESTART_BRANCH:-main}"
RAW_URL="https://raw.githubusercontent.com/${REPO}/${BRANCH}"

BIN=/usr/local/bin/marzban-xray-restart.sh
DEFAULTS=/etc/default/marzban-xray-restart
CRON_FILE=/etc/cron.d/marzban-xray-restart
LOG_FILE=/var/log/marzban-xray-restart.log

INTERVAL=""
CONTAINER="${MARZBAN_CONTAINER:-}"
API_URL="${MARZBAN_API_URL:-}"
ASSUME_YES=0
PRINT_CRON=0

die() { echo "error: $*" >&2; exit 1; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        -i|--interval) INTERVAL="${2:-}"; shift 2 ;;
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

gcd() {
    local a="$1" b="$2" t
    while (( b != 0 )); do
        t=$((a % b)); a="$b"; b="$t"
    done
    echo "$a"
}

# A classic cron entry can only repeat exactly when the cycle tiles a day.
# 40m -> 2 hours (3 runs), 45m -> 3 hours, 90m -> 3 hours, 3h -> 8 runs a day.
schedule_supported() {
    local M="$1" g L k
    (( M >= 5 && M <= 1440 )) || return 1
    g="$(gcd "$M" 60)"
    L=$((M / g))          # length of the repeating cycle, in hours
    (( 24 % L == 0 )) || return 1
    k=$((60 / g))         # runs per cycle; keep the cron file readable
    (( k <= 12 )) || return 1
    return 0
}

format_hours() {
    local -a sorted=()
    local count first last step i ok
    mapfile -t sorted < <(printf '%s\n' "$@" | sort -n -u)
    count=${#sorted[@]}
    if (( count == 24 )); then
        echo '*'
        return
    fi
    if (( count > 2 )); then
        first=${sorted[0]}
        last=${sorted[count-1]}
        step=$((sorted[1] - sorted[0]))
        ok=1
        for ((i = 2; i < count; i++)); do
            if (( sorted[i] - sorted[i-1] != step )); then ok=0; break; fi
        done
        if (( ok && step > 0 && first + step * (count - 1) == last )); then
            echo "${first}-${last}/${step}"
            return
        fi
    fi
    printf '%s\n' "${sorted[@]}" | paste -sd, -
}

cron_lines_for() {
    local M="$1" g L k i t min hour offset h
    local -A offsets=() groups=()
    local -a hours=()
    local hf minutes

    schedule_supported "$M" || return 1

    g="$(gcd "$M" 60)"
    L=$((M / g))
    k=$((60 / g))

    for ((i = 0; i < k; i++)); do
        t=$((i * M))
        min=$((t % 60))
        hour=$((t / 60))
        offsets[$min]+=" $hour"
    done

    for min in "${!offsets[@]}"; do
        hours=()
        for offset in ${offsets[$min]}; do
            for ((h = offset; h < 24; h += L)); do
                hours+=("$h")
            done
        done
        hf="$(format_hours "${hours[@]}")"
        groups[$hf]+=" $min"
    done

    for hf in "${!groups[@]}"; do
        minutes="$(printf '%s\n' ${groups[$hf]} | sort -n -u | paste -sd, -)"
        printf '%s %s * * *\n' "$minutes" "$hf"
    done | sort -k2,2
}

format_interval() {
    local m="$1"
    if (( m % 60 == 0 )); then
        echo "$((m / 60))h"
    elif (( m > 60 )); then
        echo "$((m / 60))h$((m % 60))m"
    else
        echo "${m}m"
    fi
}

nearest_supported() {
    local target="$1" x
    for ((x = 5; x <= 1440; x++)); do
        if (( x % 5 == 0 )) && schedule_supported "$x"; then
            printf '%d %d\n' "$(( x > target ? x - target : target - x ))" "$x"
        fi
    done | sort -n -k1,1 -k2,2 | head -n 4 | awk '{print $2}'
}

# ---------------------------------------------------------------- interval ---
parse_interval() {
    local value="$1" number unit
    [[ "$value" =~ ^([0-9]+)([mh])$ ]] || return 1
    number="${BASH_REMATCH[1]}"
    unit="${BASH_REMATCH[2]}"
    case "$unit" in
        m) echo "$number" ;;
        h) echo $((number * 60)) ;;
    esac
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

    if MINUTES="$(parse_interval "$INTERVAL")"; then
        if (( MINUTES >= 5 && MINUTES <= 1440 )); then
            if schedule_supported "$MINUTES"; then
                break
            fi
            suggestions="$(nearest_supported "$MINUTES" | while read -r m; do format_interval "$m"; done | paste -sd' ' -)"
            if [[ -t 0 ]]; then
                echo "interval '$INTERVAL' has no exact classic cron form."
                echo "try one of: $suggestions"
                INTERVAL=""
                continue
            fi
            die "interval '$INTERVAL' has no exact classic cron form; try: $suggestions"
        else
            if [[ -t 0 ]]; then
                echo "interval '$INTERVAL' is out of range (5m to 24h)."
                INTERVAL=""
                continue
            fi
            die "interval '$INTERVAL' is out of range (5m to 24h)"
        fi
    else
        if [[ -t 0 ]]; then
            echo "invalid interval '$INTERVAL': use minutes or hours, e.g. 40m or 3h."
            INTERVAL=""
            continue
        fi
        die "invalid interval '$INTERVAL': use minutes or hours, e.g. 40m or 3h"
    fi
done

SCHEDULE="$(cron_lines_for "$MINUTES")"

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
echo "  interval : $INTERVAL"
echo "  schedule :"
while read -r line; do echo "             $line"; done <<< "$SCHEDULE"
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

{
    echo "# marzban-xray-restart: $INTERVAL"
    echo "SHELL=/bin/bash"
    echo "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    while read -r line; do
        echo "$line root $BIN"
    done <<< "$SCHEDULE"
} > "$CRON_FILE"
chmod 644 "$CRON_FILE"

# the previous version kept a tick state; it is not used any more
rm -rf /var/lib/marzban-xray-restart

if ! systemctl is-active --quiet cron 2>/dev/null && ! systemctl is-active --quiet crond 2>/dev/null; then
    systemctl start cron 2>/dev/null || systemctl start crond 2>/dev/null || true
fi

echo "installed. checking the panel API..."
if "$BIN" --check; then
    cat <<EOF

Done.
  schedule now active in $CRON_FILE
  run now:      $BIN
  verify only:  $BIN --check
  log:          $LOG_FILE
  change it:    edit $DEFAULTS and re-run install.sh

EOF
else
    echo
    echo "warning: the API check failed, but the files are installed."
    echo "check the panel and the log: $LOG_FILE" >&2
    exit 1
fi
