#!/usr/bin/env bash
# monitoring/sources/auditd_tail.sh — file access telemetry from auditd rules
# Usage: auditd_tail.sh <session_id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly SESSION_ID="${1:?Usage: auditd_tail.sh <session_id>}"
log_debug "auditd_tail: session=${SESSION_ID}"

audit_log="/var/log/audit/audit.log"

if [[ ! -r "$audit_log" ]]; then
    # If not running as root or auditd not logging, exit cleanly
    log_warn "auditd_tail: audit log $audit_log not accessible"
    exit 0
fi

# Tail audit log for entries matching key "mirage_watch"
tail -Fn0 "$audit_log" 2>/dev/null | grep --line-buffered "key=\"mirage_watch\"" | while IFS= read -r line; do
    ts=$(now_utc)
    res_path=$(echo "$line" | grep -o 'name="[^"]*"' | cut -d'"' -f2 || echo "")
    cmd_name=$(echo "$line" | grep -o 'comm="[^"]*"' | cut -d'"' -f2 || echo "")
    pid_val=$(echo "$line" | grep -o 'pid=[0-9]*' | cut -d'=' -f2 || echo 0)
    user_name=$(echo "$line" | grep -o 'uid=[0-9]*' | cut -d'=' -f2 || echo "")

    if [[ -n "$res_path" ]]; then
        printf '{"timestamp":"%s","source":"auditd","event_type":"file_access","resource":"%s","command":"%s","pid":%d,"user":"%s"}\n' \
            "$ts" "$res_path" "$cmd_name" "$pid_val" "$user_name"
    fi
done
