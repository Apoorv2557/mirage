#!/usr/bin/env bash
# deception/placement.sh — chooses destination directory for decoy placement
# Usage: placement.sh <category> [context_dir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly CATEGORY="${1:?Usage: placement.sh <category> [context_dir]}"
readonly CONTEXT_DIR="${2:-}"

env_root=$(environment_root)

# If context_dir provided and is inside env_root, use it
if [[ -n "$CONTEXT_DIR" ]]; then
    # Make sure path resolves safely inside env_root
    if path_inside "$env_root" "$CONTEXT_DIR"; then
        echo "$CONTEXT_DIR"
        exit 0
    fi
    # Also check if context_dir is relative to env_root
    if [[ "$CONTEXT_DIR" != /* ]]; then
        full_context="${env_root}/${CONTEXT_DIR}"
        if path_inside "$env_root" "$full_context"; then
            echo "$full_context"
            exit 0
        fi
    fi
fi

# Fallback: look up category default directory from decoy_catalog.conf
catalog_file="${MIRAGE_CONFIG}/decoy_catalog.conf"
default_sub=""

if [[ -f "$catalog_file" ]]; then
    while IFS= read -r line; do
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        cat_col=$(echo "$line" | awk -F ' :: ' '{print $1}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        dir_col=$(echo "$line" | awk -F ' :: ' '{print $4}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        if [[ "$cat_col" == "$CATEGORY" && -n "$dir_col" ]]; then
            default_sub="$dir_col"
            break
        fi
    done < "$catalog_file"
fi

if [[ -z "$default_sub" ]]; then
    case "$CATEGORY" in
        credentials)   default_sub="Credentials" ;;
        database)      default_sub="Database" ;;
        configuration) default_sub="Projects/atlas/config" ;;
        ssh)           default_sub=".ssh" ;;
        backups)       default_sub="Backups" ;;
        *)             default_sub="Documents" ;;
    esac
fi

resolved_path="${env_root}/${default_sub}"
mkdir -p "$resolved_path" 2>/dev/null || true
echo "$resolved_path"
