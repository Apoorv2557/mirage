#!/usr/bin/env bash
# intelligence/engine.sh — reads session event log, prints current state JSON
# Usage: engine.sh <session_id> [--trace]
#        or: engine.sh --events <events_file> [--trace]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

TRACE=0
SESSION_ID=""
EVENTS_FILE=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --trace)
            TRACE=1
            shift
            ;;
        --events)
            EVENTS_FILE="$2"
            shift 2
            ;;
        *)
            if [[ -z "$SESSION_ID" ]]; then
                SESSION_ID="$1"
                shift
            else
                log_error "Unknown argument: $1"
                exit 1
            fi
            ;;
    esac
done

if [[ -z "$EVENTS_FILE" ]]; then
    if [[ -z "$SESSION_ID" ]]; then
        # Read from stdin
        EVENTS_FILE="/dev/stdin"
    else
        EVENTS_FILE=$(session_event_log "$SESSION_ID")
        if [[ ! -f "$EVENTS_FILE" ]]; then
            log_error "Session event log not found: $EVENTS_FILE"
            exit 1
        fi
    fi
fi

# Load parameters from mirage.conf
conf_file="${MIRAGE_CONFIG}/mirage.conf"
halflife=$(config_get "$conf_file" "halflife" "60")
tau=$(config_get "$conf_file" "tau" "20")
risk_cap=$(config_get "$conf_file" "risk_cap" "100")
rules_file="${MIRAGE_CONFIG}/rules.conf"

mitre_conf="${MIRAGE_CONFIG}/mitre.conf"

# Execute awk math engine and pipe each state line through state.jq
AWK_CMD="awk"
if command -v gawk >/dev/null 2>&1; then
    AWK_CMD="gawk"
fi

mitre_json="[]"
if (( TRACE == 0 )) && [[ -f "$EVENTS_FILE" && "$EVENTS_FILE" != "/dev/stdin" ]]; then
    mitre_json=$("$AWK_CMD" -v mitre_conf="$mitre_conf" -f "${SCRIPT_DIR}/mitre_summary.awk" "$EVENTS_FILE" 2>/dev/null || echo "[]")
fi

"$AWK_CMD" -v halflife="$halflife" \
    -v tau="$tau" \
    -v risk_cap="$risk_cap" \
    -v rules_file="$rules_file" \
    -v trace="$TRACE" \
    -f "${SCRIPT_DIR}/engine.awk" "$EVENTS_FILE" | while IFS= read -r line; do
        if [[ -n "$line" ]]; then
            if (( TRACE == 0 )); then
                jq -c --argjson mitre "$mitre_json" -f "${SCRIPT_DIR}/state.jq" <<< "$line"
            else
                jq -c -f "${SCRIPT_DIR}/state.jq" <<< "$line"
            fi
        fi
    done
