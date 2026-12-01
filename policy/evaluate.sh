#!/usr/bin/env bash
# policy/evaluate.sh — state in, list of satisfied adaptation rules out
# Usage: evaluate.sh <state_json>
#        or: cat state.json | evaluate.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

if [[ $# -ge 1 && -n "$1" ]]; then
    state_input="$1"
else
    state_input=$(cat)
fi

if [[ -z "$state_input" ]] || ! json_valid "$state_input"; then
    log_error "evaluate: invalid state JSON"
    echo "[]"
    exit 0
fi

jq -c -f "${SCRIPT_DIR}/evaluate.jq" <<< "$state_input"
