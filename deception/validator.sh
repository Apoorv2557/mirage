#!/usr/bin/env bash
# deception/validator.sh — the final safety gate before any decoy is written
# Usage: validator.sh <file_path> <env_root> <session_id> <token> <max_session_decoys>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly FILE_PATH="${1:?Usage: validator.sh <file_path> <env_root> <session_id> <token> <max_decoys>}"
readonly ENV_ROOT="${2:?env_root required}"
readonly SESSION_ID="${3:?session_id required}"
readonly TOKEN="${4:?token required}"
readonly MAX_DECOYS="${5:?max_decoys required}"

# Check 1: No dotdot
if path_has_dotdot "$FILE_PATH"; then
    echo "REJECT: path contains '..': $FILE_PATH" >&2
    exit 1
fi

# Check 2: Destination inside environment root
if ! path_inside "$ENV_ROOT" "$FILE_PATH"; then
    echo "REJECT: path outside environment root ($ENV_ROOT): $FILE_PATH" >&2
    exit 1
fi

# Check 3: No symlinks in path
if has_symlink "$FILE_PATH"; then
    echo "REJECT: symlink in path: $FILE_PATH" >&2
    exit 1
fi

# Check 4: Allowed extension
conf_file="${MIRAGE_CONFIG}/mirage.conf"
allowed_exts=$(config_get "$conf_file" "allowed_extensions" "txt,conf,sql,key,pem,csv,json,xml,bak,log,sh,yml")
base_name=$(basename "$FILE_PATH")
if ! validate_extension "$base_name" "$allowed_exts"; then
    echo "REJECT: extension not allowed for $FILE_PATH (allowed: $allowed_exts)" >&2
    exit 1
fi

# Check 5: File does not already exist (no overwrite)
if [[ -e "$FILE_PATH" ]]; then
    echo "REJECT: file already exists (no overwrite permitted): $FILE_PATH" >&2
    exit 1
fi

# Check 6: Session decoy budget not exceeded
curr_decoys=$(session_decoy_count "$SESSION_ID")
if (( curr_decoys >= MAX_DECOYS )); then
    echo "REJECT: session decoy budget exceeded ($curr_decoys >= $MAX_DECOYS)" >&2
    exit 1
fi

# Check 7: Token is unique
registry=$(session_decoy_registry "$SESSION_ID")
if [[ -f "$registry" ]] && grep -q -F "$TOKEN" "$registry" 2>/dev/null; then
    echo "REJECT: token already used in session: $TOKEN" >&2
    exit 1
fi

exit 0
