#!/usr/bin/env bash
# core/replay.sh — feeds a recorded event file through ingest.sh
# Usage: replay.sh <event_file> [session_id] [arm]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly EVENT_FILE="${1:?Usage: replay.sh <event_file> [session_id] [arm]}"
readonly SESSION_ID="${2:-$(generate_session_id)}"
readonly ARM="${3:-adaptive}"

if [[ ! -f "$EVENT_FILE" ]]; then
    log_error "Event file not found: $EVENT_FILE"
    exit 1
fi

log_info "Starting replay for session: $SESSION_ID (arm: $ARM)"

# Initialise fresh session
"${SCRIPT_DIR}/session.sh" new "$ARM" "$SESSION_ID" >/dev/null

registry=$(session_decoy_registry "$SESSION_ID")

# Process line by line, replacing @@TOKEN:<rel_path>@@ if needed
temp_stream=$(mktemp)
while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" ]] && continue

    # Check for @@TOKEN:...@@
    if [[ "$line" =~ @@TOKEN:([^@]+)@@ ]]; then
        rel_target="${BASH_REMATCH[1]}"
        real_token=""
        if [[ -f "$registry" ]]; then
            real_token=$(grep -F "$rel_target" "$registry" 2>/dev/null | head -n1 | awk '{print $4}' || true)
        fi
        if [[ -z "$real_token" ]]; then
            real_token="MIRAGE-canary-sample"
        fi
        line="${line//@@TOKEN:${rel_target}@@/${real_token}}"
    fi

    echo "$line" >> "$temp_stream"
done < "$EVENT_FILE"

# Feed processed events into ingest.sh
"${SCRIPT_DIR}/ingest.sh" "$SESSION_ID" "$temp_stream"

rm -f "$temp_stream"

log_info "Replay finished. Generating profile..."
"${MIRAGE_HOME}/intelligence/profile.sh" "$SESSION_ID" 2>/dev/null || true

# Print final state
state_f=$(session_state_file "$SESSION_ID")
if [[ -f "$state_f" ]]; then
    cat "$state_f"
fi
