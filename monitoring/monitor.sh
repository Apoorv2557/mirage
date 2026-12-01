#!/usr/bin/env bash
# monitoring/monitor.sh — orchestrates enabled telemetry sources into ingest.sh
# Usage: monitor.sh <session_id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly SESSION_ID="${1:?Usage: monitor.sh <session_id>}"

mon_conf="${MIRAGE_CONFIG}/monitoring.conf"
if [[ ! -f "$mon_conf" ]]; then
    log_fatal "Monitoring config missing: $mon_conf"
fi

pids=()

cleanup() {
    log_info "Stopping monitoring sources..."
    for pid in "${pids[@]}"; do
        kill "$pid" 2>/dev/null || true
    done
}
trap cleanup EXIT INT TERM

log_info "Starting monitoring sources for session $SESSION_ID..."

while IFS= read -r line; do
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    source_id=$(echo "$line" | awk -F ' :: ' '{print $1}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    enabled=$(echo "$line" | awk -F ' :: ' '{print $2}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    cmd_rel=$(echo "$line" | awk -F ' :: ' '{print $3}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

    if [[ "$enabled" == "yes" ]]; then
        full_cmd="${MIRAGE_HOME}/${cmd_rel}"
        if [[ -x "$full_cmd" || -f "$full_cmd" ]]; then
            log_info "Launching monitor: $source_id"
            bash "$full_cmd" "$SESSION_ID" | "${MIRAGE_HOME}/core/ingest.sh" "$SESSION_ID" &
            pids+=("$!")
        else
            log_warn "Monitor script not found or executable: $full_cmd"
        fi
    fi
done < "$mon_conf"

wait
