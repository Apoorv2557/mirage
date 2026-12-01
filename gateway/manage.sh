#!/usr/bin/env bash
# gateway/manage.sh — CLI manager for the MIRAGE Remote Deception Gateway (RDG)
# Usage: manage.sh <start|stop|restart|status|logs|diagnose> [options]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly SUBCOMMAND="${1:-status}"
shift || true

export PYTHONPATH="${MIRAGE_HOME}:${PYTHONPATH:-}"

case "$SUBCOMMAND" in
    start)
        log_info "Starting MIRAGE Remote Deception Gateway..."
        python3 -m gateway.daemon start "$@"
        ;;
    stop)
        log_info "Stopping MIRAGE Remote Deception Gateway..."
        python3 -m gateway.daemon stop "$@"
        ;;
    restart)
        log_info "Restarting MIRAGE Remote Deception Gateway..."
        python3 -m gateway.daemon restart "$@"
        ;;
    status)
        python3 -m gateway.daemon status "$@"
        ;;
    logs)
        log_file="${MIRAGE_HOME}/runtime/gateway/gateway_events.jsonl"
        if [[ -f "$log_file" ]]; then
            tail -n 30 "$log_file"
        else
            echo "No gateway events logged yet (${log_file} does not exist)."
        fi
        ;;
    diagnose)
        python3 -m gateway.daemon diagnose "$@"
        ;;
    *)
        echo "Usage: mirage gateway <start|stop|restart|status|logs|diagnose>"
        exit 1
        ;;
esac
