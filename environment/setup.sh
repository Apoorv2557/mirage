#!/usr/bin/env bash
# environment/setup.sh — sets up the controlled environment tree for a session
# Usage: setup.sh <session_id> [arm]
# Arms: static_minimal, static_full, adaptive (default)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly SESSION_ID="${1:?Usage: setup.sh <session_id> [arm]}"
readonly ARM="${2:-adaptive}"

env_root=$(environment_root)
registry=$(session_decoy_registry "$SESSION_ID")

mkdir -p "$env_root"
mkdir -p "$(dirname "$registry")"

tpl_dir="${SCRIPT_DIR}/templates"
if [[ ! -d "$tpl_dir" ]]; then
    log_fatal "environment/setup: templates directory missing at $tpl_dir"
fi

log_info "Setting up environment for session $SESSION_ID (arm: $ARM)"

# Copy seed decoy tree into environment root
cp -r "${tpl_dir}/"* "$env_root/"

# Register seed decoys in decoys.tsv
now_ts=$(now_utc)
seq_num=0

while IFS= read -r f; do
    seq_num=$(( seq_num + 1 ))
    decoy_id=$(generate_decoy_id "$seq_num")
    rel_path="${f#"${env_root}/"}"
    cat_name="recon"

    case "$rel_path" in
        Credentials/*) cat_name="credentials" ;;
        Database/*)    cat_name="database" ;;
        SSH/*)         cat_name="ssh" ;;
        Backups/*)     cat_name="backups" ;;
        Projects/*)    cat_name="configuration" ;;
        Documents/*)   cat_name="recon" ;;
    esac

    # Extract token if present
    token="NONE"
    tok_match=$(grep -oE "MIRAGE-[A-Za-z0-9_-]+" "$f" | head -n1 || true)
    if [[ -n "$tok_match" ]]; then
        token="$tok_match"
    fi

    # Randomise metadata
    "${MIRAGE_HOME}/deception/metadata.sh" "$f" 2>/dev/null || true

    # Record in registry if not already registered
    if ! grep -q -F "$f" "$registry" 2>/dev/null; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$decoy_id" "seed" "$cat_name" "$f" "$token" "$now_ts" >> "$registry"
    fi
done < <(find "$env_root" -type f | sort)

# If arm is static_full, pre-plant all catalog decoys up to the cap
if [[ "$ARM" == "static_full" ]]; then
    log_info "Planting static_full catalog decoys up to cap"
    catalog_conf="${MIRAGE_CONFIG}/decoy_catalog.conf"
    max_cap=$(config_get "${MIRAGE_CONFIG}/mirage.conf" "max_decoys_per_session" "40")

    if [[ -f "$catalog_conf" ]]; then
        while IFS= read -r line; do
            [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
            cur_count=$(session_decoy_count "$SESSION_ID")
            if (( cur_count >= max_cap )); then break; fi

            cat_col=$(echo "$line" | awk -F ' :: ' '{print $1}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            # Generate 1 decoy of this category
            req_json=$(jq -n \
                --arg sid "$SESSION_ID" \
                --arg cat "$cat_col" \
                '{request_id:"static_full_seed", session_id:$sid, category:$cat, destination:"", count:1, mode:"single"}')
            "${MIRAGE_HOME}/deception/generator.sh" <<< "$req_json" >/dev/null 2>&1 || true
        done < "$catalog_conf"
    fi
fi

# Run validation on environment
"${SCRIPT_DIR}/validate.sh" "$SESSION_ID"
log_info "Environment setup complete: $(session_decoy_count "$SESSION_ID") decoys active."
