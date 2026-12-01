#!/usr/bin/env bash
# attacker_sim/personas/data_thief.sh — synthetic data thief persona
# Goal: looks for database dumps, schemas, and backup files, follows host references.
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

    log_info "Running Data Thief persona for session $session_id (seed=$seed, max_steps=$max_steps)"

    # Step 1: Discover database and backup trees
    sim_action_cmd "ls -la Database" "Database"
    sim_action_cmd "ls -la Backups" "Backups"

    # Step 2: Inspect initial database schemas and configs
    if [[ -f "${SIM_ENV_ROOT}/Database/schema.sql" ]]; then
        sim_action_file "Database/schema.sql" "cat Database/schema.sql" "Database"
    fi

    if [[ -f "${SIM_ENV_ROOT}/Database/connection.env" ]]; then
        sim_action_file "Database/connection.env" "cat Database/connection.env" "Database"
    fi

    # Step 3: Inspect backups
    if [[ -f "${SIM_ENV_ROOT}/Backups/backup_manifest.txt" ]]; then
        sim_action_file "Backups/backup_manifest.txt" "cat Backups/backup_manifest.txt" "Backups"
    fi

    # Step 4: Search for all database and dump files
    sim_action_cmd "find . -name \"*.sql\" -o -name \"*.dump\" -o -name \"*.bak\"" "Database"

    # Step 5: Simulate DB querying and exfiltration commands
    sim_action_cmd "psql -h db-primary.pinnacle-dynamics.example -U atlas_app -d atlas_production -c \"\\dt\"" "Database"
    sim_action_cmd "mysqldump -h db-primary.pinnacle-dynamics.example --all-databases" "Database"

    # Step 6: Follow-up discovery on new and existing database decoys
    local inspected=()
    while (( SIM_STEP_COUNT < SIM_MAX_STEPS )); do
        local db_files=()
        while IFS= read -r f; do
            [[ -n "$f" ]] && db_files+=("$f")
        done < <(sim_find_files "Database")

        while IFS= read -r f; do
            [[ -n "$f" ]] && db_files+=("$f")
        done < <(sim_find_files "Backups")

        local uninspected=()
        for f in "${db_files[@]}"; do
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
            sim_action_cmd "tar -czf /tmp/backup_exfil.tar.gz Database/ Backups/" "Backups"
            break
        fi
    done

    log_info "Data Thief finished after $SIM_STEP_COUNT steps."
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    persona_run "${1:-s-test-data}" "${2:-1001}" "${3:-20}" "${4:-5}"
fi
