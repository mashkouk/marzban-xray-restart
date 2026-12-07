#!/usr/bin/env bash
# Remove marzban-xray-restart from this server.
#
#   sudo marzban-xray-restart-uninstall.sh            remove the schedule and files, keep the log
#   sudo marzban-xray-restart-uninstall.sh --purge    also delete the log

set -euo pipefail

[[ "${EUID}" -eq 0 ]] || { echo "error: run as root" >&2; exit 1; }

PURGE=0
case "${1:-}" in
    --purge) PURGE=1 ;;
    "" ) ;;
    -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
esac

rm -f /etc/cron.d/marzban-xray-restart
rm -f /usr/local/bin/marzban-xray-restart.sh
rm -f /usr/local/bin/marzban-xray-restart-uninstall.sh
rm -f /etc/default/marzban-xray-restart
rm -rf /var/lib/marzban-xray-restart

if [[ $PURGE -eq 1 ]]; then
    rm -f /var/log/marzban-xray-restart.log
    echo "removed, including the log."
else
    echo "removed. log kept at /var/log/marzban-xray-restart.log (use --purge to delete it)."
fi
