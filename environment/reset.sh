#!/usr/bin/env bash
# environment/reset.sh — wipes one session's environment and logs safely
# Usage: reset.sh <session_id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly SESSION_ID="${1:?Usage: reset.sh <session_id>}"

s_dir=$(session_dir "$SESSION_ID")
env_root=$(environment_root)

# Safety check: ensure paths are strictly inside MIRAGE_RUNTIME
if ! path_inside "${MIRAGE_RUNTIME}" "$s_dir"; then
    log_fatal "Safety violation: session dir $s_dir outside MIRAGE_RUNTIME"
fi

log_info "Resetting environment for session $SESSION_ID"

# Wipe session runtime files
if [[ -d "$s_dir" ]]; then
    rm -rf "$s_dir"
fi

# Clean environment tree
if [[ -d "$env_root" ]]; then
    find "$env_root" -mindepth 1 -delete 2>/dev/null || true
fi

log_info "Session $SESSION_ID reset complete."
