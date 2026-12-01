#!/usr/bin/env bash
# experiments/lib/experiment_lib.sh — experiment management and isolation library
# Provides: run IDs, isolated directory preparation, config snapshots, and arm orchestration.
if [[ -n "${_MIRAGE_EXPERIMENT_LIB_LOADED:-}" ]]; then
    return 0
fi
_MIRAGE_EXPERIMENT_LIB_LOADED=1
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${MIRAGE_HOME:-}" ]]; then
    MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
fi

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

# ---------------------------------------------------------------------------
# Arm Normalization & Mapping
# ---------------------------------------------------------------------------
normalize_arm() {
    local raw_arm="${1:?arm name required}"
    case "$raw_arm" in
        static_minimal|static-minimal|minimal)
            echo "static_minimal"
            ;;
        static_full|static-full|full)
            echo "static_full"
            ;;
        adaptive|rule_adaptive|rule-adaptive)
            echo "adaptive"
            ;;
        ai_adaptive|ai-adaptive|ai)
            echo "ai_adaptive"
            ;;
        *)
            echo "$raw_arm"
            ;;
    esac
}

arm_is_adaptive() {
    local arm
    arm=$(normalize_arm "$1")
    if [[ "$arm" == "adaptive" || "$arm" == "ai_adaptive" ]]; then
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------------------
# Run & Session ID Generation
# ---------------------------------------------------------------------------
generate_experiment_run_id() {
    local exp_id="${1:?experiment_id required}"
    local arm="${2:?arm required}"
    local persona="${3:?persona required}"
    local seed="${4:?seed required}"
    local rep="${5:-1}"

    local norm_arm
    norm_arm=$(normalize_arm "$arm")
    printf 'run-%s-%s-%s-s%s-r%02d' "$exp_id" "$norm_arm" "$persona" "$seed" "$rep"
}

# ---------------------------------------------------------------------------
# Configuration Snapshot Generator
# ---------------------------------------------------------------------------
create_config_snapshot() {
    local target_file="${1:?target file required}"
    local exp_id="${2:-exp_default}"
    local arm="${3:-adaptive}"
    local persona="${4:-unknown}"
    local seed="${5:-1001}"
    local rep="${6:-1}"

    mkdir -p "$(dirname "$target_file")"

    jq -c -n \
        --arg exp_id "$exp_id" \
        --arg arm "$arm" \
        --arg persona "$persona" \
        --argjson seed "$seed" \
        --argjson rep "$rep" \
        --arg created_at "$(now_utc)" \
        '{
            schema_version: 1,
            experiment_id: $exp_id,
            arm: $arm,
            persona: $persona,
            seed: $seed,
            repetition: $rep,
            created_at: $created_at,
            arms_supported: ["static_minimal", "static_full", "adaptive", "ai_adaptive"],
            seed_decoys_count: (if $arm == "static_full" then 40 else 12 end),
            is_adaptive: ($arm == "adaptive" or $arm == "ai_adaptive")
        }' > "$target_file"
}

# ---------------------------------------------------------------------------
# Isolated Experiment Run Setup
# Sets up isolated session directory and dedicated synthetic environment tree.
# ---------------------------------------------------------------------------
init_experiment_run() {
    local exp_id="${1:?experiment_id required}"
    local arm="${2:?arm required}"
    local persona="${3:?persona required}"
    local seed="${4:?seed required}"
    local rep="${5:-1}"

    local norm_arm
    norm_arm=$(normalize_arm "$arm")
    local run_id
    run_id=$(generate_experiment_run_id "$exp_id" "$norm_arm" "$persona" "$seed" "$rep")
    local session_id="s-${run_id}"

    local results_base="${MIRAGE_HOME}/results/experiments"
    local run_dir="${results_base}/${exp_id}/${run_id}"
    local s_dir
    s_dir=$(session_dir "$session_id")
    local env_dir="${s_dir}/environment"

    # Pre-create parent containers safely
    mkdir -p "${results_base}/${exp_id}" "$(dirname "$s_dir")"

    # Atomic Directory Creation: bare mkdir fails atomically if target directory already exists
    if ! mkdir "$run_dir" 2>/dev/null; then
        log_error "Run collision: atomic creation of run directory '${run_dir}' failed (already exists)."
        return 1
    fi

    if ! mkdir "$s_dir" 2>/dev/null; then
        rmdir "$run_dir" 2>/dev/null || true
        log_error "Session collision: atomic creation of session directory '${s_dir}' failed (already exists)."
        return 1
    fi

    mkdir -p "$env_dir"

    # 1. Generate Config Snapshot
    local snapshot_file="${run_dir}/config_snapshot.json"
    create_config_snapshot "$snapshot_file" "$exp_id" "$norm_arm" "$persona" "$seed" "$rep"

    # 2. Export isolated environment path strictly to this session
    export MIRAGE_ENV_ROOT="$env_dir"

    # 3. Initialize Session under the designated Arm
    "${MIRAGE_HOME}/core/session.sh" new "$norm_arm" "$session_id" >/dev/null

    # 4. Write initial run metadata
    local run_json="${run_dir}/run.json"
    jq -c -n \
        --arg exp_id "$exp_id" \
        --arg run_id "$run_id" \
        --arg sid "$session_id" \
        --arg arm "$norm_arm" \
        --arg persona "$persona" \
        --argjson seed "$seed" \
        --argjson rep "$rep" \
        --arg s_dir "runtime/sessions/${session_id}" \
        --arg env_dir "runtime/sessions/${session_id}/environment" \
        --arg start_ts "$(now_utc)" \
        '{
            schema_version: 1,
            experiment_id: $exp_id,
            run_id: $run_id,
            session_id: $sid,
            arm: $arm,
            persona: $persona,
            seed: $seed,
            repetition: $rep,
            status: "initialized",
            start_wall_clock: $start_ts,
            paths: {
                session_dir: $s_dir,
                environment_dir: $env_dir,
                events_log: ($s_dir + "/events.jsonl"),
                decisions_log: ($s_dir + "/decisions.jsonl"),
                decoys_registry: ($s_dir + "/decoys.tsv")
            }
        }' > "$run_json"

    # Output run details for caller
    echo "${run_id}|${session_id}|${run_dir}"
}
