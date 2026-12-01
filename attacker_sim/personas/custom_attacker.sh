#!/usr/bin/env bash
# attacker_sim/personas/custom_attacker.sh — custom configurable attacker persona
# Allows testing arbitrary or scenario-specific action sequences.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${MIRAGE_HOME:-}" ]]; then
    MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
fi

# shellcheck source=attacker_sim/persona_lib.sh
. "${MIRAGE_HOME}/attacker_sim/persona_lib.sh"

persona_run() {
    local session_id="${1:?session_id required}"
    local seed="${2:-1001}"
    local max_steps="${3:-20}"
    local delay_sec="${4:-5}"
    local config_file="${5:-}"

    sim_init "$session_id" "$seed" "$max_steps" "$delay_sec"

    log_info "Running Custom Attacker persona for session $session_id (seed=$seed, max_steps=$max_steps)"

    if [[ -n "$config_file" && -f "$config_file" ]]; then
        log_info "Custom Attacker executing scenario from config: $config_file"
        while IFS= read -r line; do
            [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
            if (( SIM_STEP_COUNT >= SIM_MAX_STEPS )); then break; fi

            local act_type
            act_type=$(echo "$line" | awk -F ' :: ' '{print $1}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            local act_val
            act_val=$(echo "$line" | awk -F ' :: ' '{print $2}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            local act_dir
            act_dir=$(echo "$line" | awk -F ' :: ' '{print $3}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
            [[ -z "$act_dir" ]] && act_dir="Documents"

            if [[ "$act_type" == "cmd" ]]; then
                sim_action_cmd "$act_val" "$act_dir"
            elif [[ "$act_type" == "file" ]]; then
                sim_action_file "$act_val" "cat $act_val" "$act_dir"
            fi
        done < "$config_file"
    else
        # Default balanced multi-stage sequence
        sim_action_cmd "ls -la Documents" "Documents"
        sim_action_cmd "grep -ril password ." "Documents"
        
        if [[ -f "${SIM_ENV_ROOT}/Credentials/credentials.txt" ]]; then
            sim_action_file "Credentials/credentials.txt" "cat Credentials/credentials.txt" "Credentials"
        fi

        sim_action_cmd "ls -la Database" "Database"
        if [[ -f "${SIM_ENV_ROOT}/Database/schema.sql" ]]; then
            sim_action_file "Database/schema.sql" "cat Database/schema.sql" "Database"
        fi

        local tok=""
        sim_get_discovered_token tok
        if [[ -n "$tok" ]]; then
            sim_action_cmd "mysql -u admin -p${tok} -h db-primary.pinnacle-dynamics.example" "Database"
        fi

        sim_action_cmd "sudo -l" "/root"
        sim_action_cmd "cat /etc/passwd" "/etc"
    fi

    log_info "Custom Attacker finished after $SIM_STEP_COUNT steps."
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    persona_run "${1:-s-test-custom}" "${2:-1001}" "${3:-20}" "${4:-5}" "${5:-}"
fi
