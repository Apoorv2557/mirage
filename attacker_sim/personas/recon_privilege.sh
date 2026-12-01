#!/usr/bin/env bash
# attacker_sim/personas/recon_privilege.sh — synthetic recon & privilege escalation persona
# Goal: enumerates system, users, groups, checks sudo privileges, explores configuration files.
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

    log_info "Running Recon & Privilege persona for session $session_id (seed=$seed, max_steps=$max_steps)"

    # Step 1: Broad system enumeration
    sim_action_cmd "uname -a" "/root"
    sim_action_cmd "hostname" "/root"
    sim_action_cmd "whoami" "/root"
    sim_action_cmd "id" "/root"
    sim_action_cmd "groups" "/root"

    # Step 2: Privilege escalation probing (Simulated commands, safe)
    sim_action_cmd "sudo -l" "/root"
    sim_action_cmd "sudo cat /etc/shadow" "/root"

    # Step 3: System and Project Configuration Discovery
    sim_action_cmd "cat /etc/passwd" "/etc"
    sim_action_cmd "cat /etc/hosts" "/etc"
    sim_action_cmd "ls -la Projects" "Projects"

    if [[ -f "${SIM_ENV_ROOT}/Projects/atlas_readme.txt" ]]; then
        sim_action_file "Projects/atlas_readme.txt" "cat Projects/atlas_readme.txt" "Projects"
    fi

    if [[ -f "${SIM_ENV_ROOT}/Projects/deploy.conf" ]]; then
        sim_action_file "Projects/deploy.conf" "cat Projects/deploy.conf" "Projects"
    fi

    # Step 4: Iterative exploration of configuration and project files
    local inspected=()
    while (( SIM_STEP_COUNT < SIM_MAX_STEPS )); do
        local cfg_files=()
        while IFS= read -r f; do
            [[ -n "$f" ]] && cfg_files+=("$f")
        done < <(sim_find_files "Projects")

        local uninspected=()
        for f in "${cfg_files[@]}"; do
            local seen=0
            for prev in "${inspected[@]}"; do
                if [[ "$prev" == "$f" ]]; then seen=1; break; fi
            done
            if (( seen == 0 )); then uninspected+=("$f"); fi
        done

        if (( ${#uninspected[@]} > 0 )); then
            local pick_idx=0
            prng_next_range 0 $(( ${#uninspected[@]} - 1 )) pick_idx
            local target="${uninspected[pick_idx]}"
            inspected+=("$target")

            sim_action_file "$target" "cat $target" "$(dirname "$target")"
        else
            sim_action_cmd "find / -perm -4000 2>/dev/null" "/root"
            sim_action_cmd "cat /etc/crontab" "/etc"
            break
        fi
    done

    log_info "Recon & Privilege persona finished after $SIM_STEP_COUNT steps."
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    persona_run "${1:-s-test-recon}" "${2:-1001}" "${3:-20}" "${4:-5}"
fi
