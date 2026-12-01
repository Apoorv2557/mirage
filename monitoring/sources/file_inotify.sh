#!/usr/bin/env bash
# monitoring/sources/file_inotify.sh — filesystem monitoring via inotifywait
# Usage: file_inotify.sh <session_id>
# Emits raw JSON lines on stdout
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly SESSION_ID="${1:?Usage: file_inotify.sh <session_id>}"
log_debug "file_inotify: session=${SESSION_ID}"

env_root=$(environment_root)
mkdir -p "$env_root"

if ! command -v inotifywait >/dev/null 2>&1; then
    log_warn "file_inotify: inotifywait is not installed."
    exit 0
fi

log_info "file_inotify: starting watcher on $env_root"

last_path=""
last_time=0

inotifywait -m -r -e create,modify,delete,attrib,open \
    --format '%T :: %e :: %w%f' --timefmt '%Y-%m-%dT%H:%M:%SZ' \
    "$env_root" 2>/dev/null | while IFS= read -r line; do
        ts=$(echo "$line" | awk -F ' :: ' '{print $1}')
        event_raw=$(echo "$line" | awk -F ' :: ' '{print $2}')
        full_path=$(echo "$line" | awk -F ' :: ' '{print $3}')

        now_s=$(date +%s 2>/dev/null || date +%s)
        # Burst suppression: ignore identical path accesses within 1 second
        if [[ "$full_path" == "$last_path" ]] && (( now_s - last_time < 1 )); then
            continue
        fi
        last_path="$full_path"
        last_time="$now_s"

        rel_path="${full_path#"${env_root}/"}"
        dir_name=$(dirname "$rel_path")

        ev_type="file_access"
        case "$event_raw" in
            *CREATE*) ev_type="file_create" ;;
            *MODIFY*) ev_type="file_modify" ;;
            *DELETE*) ev_type="file_delete" ;;
            *OPEN*|*ACCESS*) ev_type="file_access" ;;
        esac

        # Print raw event JSON line
        printf '{"timestamp":"%s","source":"file_inotify","event_type":"%s","resource":"%s","dir":"%s"}\n' \
            "$ts" "$ev_type" "$rel_path" "$dir_name"
    done
