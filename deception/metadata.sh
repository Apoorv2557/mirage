#!/usr/bin/env bash
# deception/metadata.sh — randomises modification time and permissions for decoys
# Usage: metadata.sh <file_path>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly FILE_PATH="${1:?Usage: metadata.sh <file_path>}"

if [[ ! -e "$FILE_PATH" ]]; then
    exit 0
fi

# Set permissions: 0644 or 0600 based on file extension
base_name=$(basename "$FILE_PATH")
case "$base_name" in
    *.key|*.pem|id_rsa*|*secret*|*passw*)
        chmod 600 "$FILE_PATH" 2>/dev/null || true
        ;;
    *)
        chmod 644 "$FILE_PATH" 2>/dev/null || true
        ;;
esac

# Randomise modification time: 30 to 180 days in the past
now_epoch=$(date +%s 2>/dev/null || date +%s)
offset_days=$(( 30 + (RANDOM % 150) ))
offset_sec=$(( offset_days * 86400 + (RANDOM % 86400) ))
target_epoch=$(( now_epoch - offset_sec ))

target_iso=$(epoch_to_iso "$target_epoch" 2>/dev/null || true)
if [[ -n "$target_iso" ]]; then
    touch -d "$target_iso" "$FILE_PATH" 2>/dev/null || true
fi
