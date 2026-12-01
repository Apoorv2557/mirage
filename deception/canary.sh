#!/usr/bin/env bash
# deception/canary.sh — generates and checks unique fake canary tokens
# Usage:
#   canary.sh generate <session_id>
#   canary.sh check <session_id> <token>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly ACTION="${1:?Usage: canary.sh <generate|check> <session_id> [token]}"
readonly SESS_ID="${2:?session_id required}"

token_prefix=$(config_get "${MIRAGE_CONFIG}/mirage.conf" "token_prefix" "MIRAGE-")

generate_token() {
    local session_id="$1"
    local registry
    registry=$(session_decoy_registry "$session_id")
    local max_attempts=50
    local attempt=0

    while (( attempt < max_attempts )); do
        attempt=$(( attempt + 1 ))
        local rand_hex
        rand_hex=$(printf '%04x%04x' $((RANDOM % 65536)) $((RANDOM % 65536)))
        local candidate="${token_prefix}${rand_hex}"

        if [[ -f "$registry" ]]; then
            if ! grep -q -F "$candidate" "$registry" 2>/dev/null; then
                echo "$candidate"
                return 0
            fi
        else
            echo "$candidate"
            return 0
        fi
    done

    # Fallback with epoch timestamp for guaranteed uniqueness
    local epoch_now
    epoch_now=$(date +%s 2>/dev/null || date +%s)
    echo "${token_prefix}${epoch_now}-${RANDOM}"
}

check_token() {
    local session_id="$1"
    local token="${2:?token required}"
    local ev_log
    ev_log=$(session_event_log "$session_id")

    if [[ -f "$ev_log" ]] && grep -q -F "$token" "$ev_log" 2>/dev/null; then
        return 0
    fi
    return 1
}

case "$ACTION" in
    generate)
        generate_token "$SESS_ID"
        ;;
    check)
        token="${3:?token required for check}"
        if check_token "$SESS_ID" "$token"; then
            echo "SEEN"
            exit 0
        else
            echo "NOT_SEEN"
            exit 1
        fi
        ;;
    *)
        log_error "Unknown canary action: $ACTION"
        exit 1
        ;;
esac
