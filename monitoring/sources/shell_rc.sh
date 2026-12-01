#!/usr/bin/env bash
# monitoring/sources/shell_rc.sh — captures attacker commands from a shell wrapper
# Usage: shell_rc.sh <session_id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/../.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly SESSION_ID="${1:?Usage: shell_rc.sh <session_id>}"

env_root=$(environment_root)
fifo_log="${MIRAGE_RUNTIME}/sessions/${SESSION_ID}/.cmd_pipe"
mkdir -p "$(dirname "$fifo_log")"

if [[ ! -p "$fifo_log" ]]; then
    mkfifo "$fifo_log" 2>/dev/null || true
fi

# If pipe exists, tail it and format as raw events
if [[ -p "$fifo_log" ]]; then
    while IFS= read -r cmd_line; do
        [[ -z "$cmd_line" ]] && continue
        ts=$(now_utc)
        cwd_val=$(pwd)
        printf '{"timestamp":"%s","source":"shell_rc","event_type":"command_exec","command":"%s","dir":"%s"}\n' \
            "$ts" "$cmd_line" "$cwd_val"
    done < "$fifo_log"
fi
