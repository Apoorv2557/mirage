#!/usr/bin/env bash
# core/ingest.sh — reads raw events, pushes through pipeline (normalise -> store -> engine -> controller)
# Usage: ingest.sh <session_id> [raw_events_file]
#        or: cat raw_events.jsonl | ingest.sh <session_id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly SESSION_ID="${1:?Usage: ingest.sh <session_id> [raw_events_file]}"
INPUT_FILE="${2:-/dev/stdin}"

s_dir=$(session_dir "$SESSION_ID")
if [[ ! -d "$s_dir" ]]; then
    # Auto-initialize session if it doesn't exist
    "${SCRIPT_DIR}/session.sh" new adaptive "$SESSION_ID" >/dev/null
fi

ev_log=$(session_event_log "$SESSION_ID")
state_f=$(session_state_file "$SESSION_ID")

# Acquire per-session lock
lock_fd=$(session_lock "$SESSION_ID")
trap 'session_unlock "$lock_fd"' EXIT INT TERM

# Count existing events for sequence numbering
current_seq=$(grep -c '' "$ev_log" 2>/dev/null || echo 0)

# Process raw events line by line
while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
    [[ -z "$raw_line" || "$raw_line" =~ ^[[:space:]]*$ ]] && continue

    current_seq=$(( current_seq + 1 ))

    # 1. Normalise
    norm_event=""
    norm_status=0
    norm_event=$(printf '%s\n' "$raw_line" | "${MIRAGE_HOME}/events/normalize.sh" "$SESSION_ID" "$current_seq") || norm_status=$?

    if (( norm_status == 4 )); then
        # Ignored (mirage's own writes)
        current_seq=$(( current_seq - 1 ))
        continue
    elif (( norm_status != 0 )) || [[ -z "$norm_event" ]]; then
        log_warn "ingest: event seq=$current_seq rejected by normaliser (status=$norm_status)"
        continue
    fi

    # 2. Append to event log
    echo "$norm_event" >> "$ev_log"

    # 3. Intelligence engine update
    state_json=$("${MIRAGE_HOME}/intelligence/engine.sh" "$SESSION_ID" 2>/dev/null || true)
    if [[ -n "$state_json" ]]; then
        echo "$state_json" > "$state_f"

        # 4. Policy controller evaluation
        decision_out=$("${MIRAGE_HOME}/policy/controller.sh" "$SESSION_ID" "$state_json" 2>/dev/null || true)
        if [[ -n "$decision_out" ]]; then
            # Print decision JSON line to stdout
            echo "$decision_out"
        fi
    fi

    # 5. Alert notification evaluation (log sink + optional webhook)
    "${MIRAGE_HOME}/core/notify.sh" "$SESSION_ID" "$norm_event" "${state_json:-}" >/dev/null 2>&1 || true
done < "$INPUT_FILE"
