#!/usr/bin/env bash
# deception/generator.sh — creates synthetic decoys approved by policy/controller.sh
# Usage: generator.sh <request_json>
#        or: cat request.json | generator.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

if [[ $# -ge 1 && -n "$1" ]]; then
    request_json="$1"
else
    request_json=$(cat)
fi

if [[ -z "$request_json" ]] || ! json_valid "$request_json"; then
    log_error "generator: invalid request JSON"
    echo '{"status":"error","created":[],"failures":["invalid_request_json"]}'
    exit 1
fi

req_id=$(json_get "$request_json" "request_id")
sess_id=$(json_get "$request_json" "session_id")
category=$(json_get "$request_json" "category")
destination=$(json_get "$request_json" "destination")
count=$(json_get "$request_json" "count")
mode=$(json_get "$request_json" "mode")
log_debug "generator: mode=${mode}"
event_ts=$(json_get "$request_json" "event_ts")
[[ -z "$event_ts" ]] && event_ts=$(now_utc)

# Load config settings
conf_file="${MIRAGE_CONFIG}/mirage.conf"
env_root=$(environment_root)
max_session_decoys=$(config_get "$conf_file" "max_decoys_per_session" "40")

# Load fake company data from world.conf
world_file="${MIRAGE_CONFIG}/world.conf"
company_name=$(config_get "$world_file" "company_name" "Acme Corp")
domain=$(config_get "$world_file" "domain" "acme.example")
hostname=$(config_get "$world_file" "hostname_web" "web01.corp.acme.example")
user_name=$(config_get "$world_file" "user_admin" "admin")
project=$(config_get "$world_file" "project_primary" "atlas")
reference="REF-${RANDOM}"

# Resolve destination directory
if [[ -z "$destination" || ! -d "$destination" ]]; then
    destination=$("${SCRIPT_DIR}/placement.sh" "$category" "$destination")
fi
mkdir -p "$destination" 2>/dev/null || true

# Collect catalog entries for this category
catalog_file="${MIRAGE_CONFIG}/decoy_catalog.conf"
declare -a cat_names=()
declare -a cat_tpls=()

if [[ -f "$catalog_file" ]]; then
    while IFS= read -r line; do
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        c_cat=$(echo "$line" | awk -F ' :: ' '{print $1}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        c_name=$(echo "$line" | awk -F ' :: ' '{print $2}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        c_tpl=$(echo "$line" | awk -F ' :: ' '{print $3}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

        if [[ "$c_cat" == "$category" && -n "$c_tpl" ]]; then
            cat_names+=("$c_name")
            cat_tpls+=("$c_tpl")
        fi
    done < "$catalog_file"
fi

if (( ${#cat_names[@]} == 0 )); then
    echo "{\"status\":\"error\",\"created\":[],\"failures\":[\"no_catalog_entries_for_${category}\"]}"
    exit 0
fi

# Decoy registry
registry=$(session_decoy_registry "$sess_id")
mkdir -p "$(dirname "$registry")"

created_items=()
failure_items=()
total_catalog=${#cat_names[@]}

for (( i = 0; i < count; i++ )); do
    idx=$(( i % total_catalog ))
    decoy_name="${cat_names[idx]}"
    tpl_rel="${cat_tpls[idx]}"
    tpl_path="${SCRIPT_DIR}/templates/${tpl_rel}"

    if [[ ! -f "$tpl_path" ]]; then
        failure_items+=("\"template_missing_${tpl_rel}\"")
        continue
    fi

    # Generate canary token
    token=$("${SCRIPT_DIR}/canary.sh" generate "$sess_id")

    # Generate decoy sequence number and ID
    current_total=$(session_decoy_count "$sess_id")
    seq_num=$(( current_total + 1 ))
    decoy_id=$(generate_decoy_id "$seq_num")

    # Target file path
    target_file="${destination}/${decoy_name}"
    # If target already exists, add decoy_id suffix before extension
    if [[ -e "$target_file" ]]; then
        ext="${decoy_name##*.}"
        base="${decoy_name%.*}"
        target_file="${destination}/${base}_${decoy_id}.${ext}"
        sfx=1
        while [[ -e "$target_file" ]]; do
            target_file="${destination}/${base}_${decoy_id}_${sfx}.${ext}"
            sfx=$(( sfx + 1 ))
        done
    fi

    # Validator safety gate
    val_out=""
    if ! val_out=$("${SCRIPT_DIR}/validator.sh" "$target_file" "$env_root" "$sess_id" "$token" "$max_session_decoys" 2>&1); then
        failure_items+=("\"validation_failed: ${val_out}\"")
        continue
    fi

    # Render template
    rendered=$(sed \
        -e "s|{{TOKEN}}|${token}|g" \
        -e "s|{{HOST}}|${hostname}|g" \
        -e "s|{{DOMAIN}}|${domain}|g" \
        -e "s|{{USER}}|${user_name}|g" \
        -e "s|{{PROJECT}}|${project}|g" \
        -e "s|{{COMPANY}}|${company_name}|g" \
        -e "s|{{REF}}|${reference}|g" \
        "$tpl_path")

    # Write file safely
    mkdir -p "$(dirname "$target_file")"
    printf '%s\n' "$rendered" > "$target_file"

    # Set metadata
    "${SCRIPT_DIR}/metadata.sh" "$target_file" 2>/dev/null || true

    # Register in decoys.tsv: decoy_id, request_id, category, path, token, created_at
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$decoy_id" "$req_id" "$category" "$target_file" "$token" "$event_ts" >> "$registry"

    # Add to created array
    created_items+=("{\"path\":\"${target_file}\",\"category\":\"${category}\",\"decoy_id\":\"${decoy_id}\",\"token\":\"${token}\"}")
done

status="ok"
if (( ${#created_items[@]} == 0 )); then
    status="error"
elif (( ${#created_items[@]} < count )); then
    status="partial"
fi

created_json="["
for (( c = 0; c < ${#created_items[@]}; c++ )); do
    if (( c > 0 )); then created_json="${created_json},"; fi
    created_json="${created_json}${created_items[c]}"
done
created_json="${created_json}]"

failures_json="["
for (( f = 0; f < ${#failure_items[@]}; f++ )); do
    if (( f > 0 )); then failures_json="${failures_json},"; fi
    failures_json="${failures_json}${failure_items[f]}"
done
failures_json="${failures_json}]"

echo "{\"status\":\"${status}\",\"created\":${created_json},\"failures\":${failures_json}}"
