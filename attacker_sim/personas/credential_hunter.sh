#!/usr/bin/env bash
# attacker_sim/personas/credential_hunter.sh — synthetic credential hunter persona
# Goal: searches for passwords and keys, opens credential files, reuses discovered tokens.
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
    local max_steps="${3:-25}"
    local delay_sec="${4:-5}"

    sim_init "$session_id" "$seed" "$max_steps" "$delay_sec"

    log_info "Running Credential Hunter persona for session $session_id (seed=$seed, max_steps=$max_steps)"

    # Step 1: Initial Reconnaissance
    sim_action_cmd "ls -la" "Documents"
    sim_action_cmd "tree Documents" "Documents"

    # Step 2: Credential Search
    sim_action_cmd "grep -ril password ." "Documents"
    sim_action_cmd "grep -ril token ." "Documents"

    # Step 3: Access Seed Credentials
    if [[ -f "${SIM_ENV_ROOT}/Credentials/credentials.txt" ]]; then
        sim_action_file "Credentials/credentials.txt" "cat Credentials/credentials.txt" "Credentials"
    fi

    if [[ -f "${SIM_ENV_ROOT}/Credentials/service_keys.conf" ]]; then
        sim_action_file "Credentials/service_keys.conf" "cat Credentials/service_keys.conf" "Credentials"
    fi

    # Step 4: Token Reuse (if canary token was extracted)
    local token=""
    sim_get_discovered_token token
    if [[ -n "$token" ]]; then
        sim_action_cmd "mysql -u root -p${token} -h db-primary.pinnacle-dynamics.example" "Database"
    fi

    # Step 5: Iterative exploration of Credentials directory (including newly generated decoys)
    local inspected=()
    while (( SIM_STEP_COUNT < SIM_MAX_STEPS )); do
        local cred_files=()
        while IFS= read -r f; do
            [[ -n "$f" ]] && cred_files+=("$f")
        done < <(sim_find_files "Credentials")

        local uninspected=()
        for f in "${cred_files[@]}"; do
            local seen=0
            for prev in "${inspected[@]}"; do
                if [[ "$prev" == "$f" ]]; then seen=1; break; fi
            done
            if (( seen == 0 )); then uninspected+=("$f"); fi
        done

        if (( ${#uninspected[@]} > 0 )); then
            # Pick a target using deterministic PRNG
            local pick_idx=0
            prng_next_range 0 $(( ${#uninspected[@]} - 1 )) pick_idx
            local target="${uninspected[pick_idx]}"
            inspected+=("$target")

            sim_action_cmd "ls -la $(dirname "$target")" "$(dirname "$target")"
            sim_action_file "$target" "cat $target" "$(dirname "$target")"

            # Check if new token discovered and simulate reuse
            sim_get_discovered_token token
            if [[ -n "$token" && $(( SIM_STEP_COUNT % 3 )) == 0 ]]; then
                sim_action_cmd "curl -H \"Authorization: Bearer ${token}\" https://api.pinnacle-dynamics.example/v1/auth" "Credentials"
            fi
        else
            # Deep search across environment
            sim_action_cmd "find . -name \"*.key\" -o -name \"*.pem\"" "Credentials"
            break
        fi
    done

    log_info "Credential Hunter finished after $SIM_STEP_COUNT steps."
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    persona_run "${1:-s-test-cred}" "${2:-1001}" "${3:-20}" "${4:-5}"
fi
