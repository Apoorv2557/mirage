#!/usr/bin/env bash
# experiments/runner.sh — batch experiment runner across multi-arm experimental conditions
# Usage: runner.sh [options]
#   --exp-id <ID>       Experiment identifier (default: exp_eval)
#   --arms <A,B,...>    Comma-separated list of arms (default: static_minimal,static_full,adaptive)
#   --personas <P,...>  Comma-separated list of personas (default: credential_hunter,data_thief,recon_privilege,fingerprinter)
#   --seeds <S,...>     Comma-separated list or range (e.g. 1001-1003) (default: 1001)
#   --repetitions <N>   Number of repetitions per condition (default: 1)
#   --steps <N>         Maximum action budget per persona run (default: 20)
#   --delay <D>         Virtual seconds delay between actions (default: 5)
#   --dry-run           Print planned execution matrix without running
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${MIRAGE_HOME:-}" ]]; then
    MIRAGE_HOME="$(cd "${SCRIPT_DIR}/.." && pwd)"
fi

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"
# shellcheck source=experiments/lib/experiment_lib.sh
. "${MIRAGE_HOME}/experiments/lib/experiment_lib.sh"

EXP_ID="exp_eval"
ARMS_RAW="static_minimal,static_full,adaptive"
PERSONAS_RAW="credential_hunter,data_thief,recon_privilege,fingerprinter"
SEEDS_RAW="1001"
REPETITIONS=1
STEPS=20
DELAY=5
DRY_RUN=0

usage() {
    cat << EOF
Usage: runner.sh [options]

Options:
  --exp-id <ID>       Experiment identifier (default: exp_eval)
  --arms <A,...>      Comma-separated list of arms (default: static_minimal,static_full,adaptive)
                      Supported: static_minimal, static_full, adaptive
  --personas <P,...>  Comma-separated list of personas
                      Supported: credential_hunter, data_thief, recon_privilege, fingerprinter, custom_attacker
  --seeds <S,...>     Seed list (e.g. 1001,1002) or range (e.g. 1001-1003)
  --repetitions <N>   Number of repetitions per condition (default: 1)
  --steps <N>         Maximum action steps per persona (default: 20)
  --delay <D>         Virtual seconds per step (default: 5)
  --dry-run           Display execution plan without executing
  -h, --help          Show this help message
EOF
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --exp-id)
            EXP_ID="$2"
            shift 2
            ;;
        --arms)
            ARMS_RAW="$2"
            shift 2
            ;;
        --personas)
            PERSONAS_RAW="$2"
            shift 2
            ;;
        --seeds)
            SEEDS_RAW="$2"
            shift 2
            ;;
        --repetitions|-r)
            REPETITIONS="$2"
            shift 2
            ;;
        --steps)
            STEPS="$2"
            shift 2
            ;;
        --delay)
            DELAY="$2"
            shift 2
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        -h|--help)
            usage
            ;;
        *)
            log_error "Unknown option: $1"
            usage
            ;;
    esac
done

# Parse arms
IFS=',' read -r -a ARMS_LIST <<< "$ARMS_RAW"
NORMALIZED_ARMS=()
for a in "${ARMS_LIST[@]}"; do
    norm=$(normalize_arm "$a")
    NORMALIZED_ARMS+=("$norm")
done

# Parse personas
IFS=',' read -r -a PERSONAS_LIST <<< "$PERSONAS_RAW"
for p in "${PERSONAS_LIST[@]}"; do
    p_script="${MIRAGE_HOME}/attacker_sim/personas/${p}.sh"
    if [[ ! -f "$p_script" ]]; then
        log_fatal "Persona script not found: $p_script"
    fi
done

# Parse seeds (range or comma-separated)
SEEDS_LIST=()
if [[ "$SEEDS_RAW" =~ ^([0-9]+)-([0-9]+)$ ]]; then
    start_s="${BASH_REMATCH[1]}"
    end_s="${BASH_REMATCH[2]}"
    for (( s=start_s; s<=end_s; s++ )); do
        SEEDS_LIST+=("$s")
    done
else
    IFS=',' read -r -a RAW_SEEDS <<< "$SEEDS_RAW"
    for s in "${RAW_SEEDS[@]}"; do
        SEEDS_LIST+=("$s")
    done
fi

TOTAL_RUNS=$(( ${#NORMALIZED_ARMS[@]} * ${#PERSONAS_LIST[@]} * ${#SEEDS_LIST[@]} * REPETITIONS ))

log_info "============================================================"
log_info " MIRAGE Experiment Runner: ${EXP_ID}"
log_info " Arms (${#NORMALIZED_ARMS[@]}):        ${NORMALIZED_ARMS[*]}"
log_info " Personas (${#PERSONAS_LIST[@]}):    ${PERSONAS_LIST[*]}"
log_info " Seeds (${#SEEDS_LIST[@]}):       ${SEEDS_LIST[*]}"
log_info " Repetitions:   ${REPETITIONS}"
log_info " Steps/Run:     ${STEPS} (delay: ${DELAY}s)"
log_info " Total Runs:    ${TOTAL_RUNS}"
log_info "============================================================"

if (( DRY_RUN == 1 )); then
    log_info "DRY RUN MODE: Planned Execution Matrix:"
    current_run=0
    for (( rep=1; rep<=REPETITIONS; rep++ )); do
        for seed in "${SEEDS_LIST[@]}"; do
            for persona in "${PERSONAS_LIST[@]}"; do
                for arm in "${NORMALIZED_ARMS[@]}"; do
                    current_run=$(( current_run + 1 ))
                    run_id=$(generate_experiment_run_id "$EXP_ID" "$arm" "$persona" "$seed" "$rep")
                    printf '  [%03d/%03d] %s (arm=%s, persona=%s, seed=%d, rep=%d)\n' \
                        "$current_run" "$TOTAL_RUNS" "$run_id" "$arm" "$persona" "$seed" "$rep"
                done
            done
        done
    done
    exit 0
fi

# Execution loop
completed_runs=0
failed_runs=0

for (( rep=1; rep<=REPETITIONS; rep++ )); do
    for seed in "${SEEDS_LIST[@]}"; do
        for persona in "${PERSONAS_LIST[@]}"; do
            for arm in "${NORMALIZED_ARMS[@]}"; do
                completed_runs=$(( completed_runs + 1 ))
                run_id=$(generate_experiment_run_id "$EXP_ID" "$arm" "$persona" "$seed" "$rep")
                log_info "[${completed_runs}/${TOTAL_RUNS}] Executing run: ${run_id}"

                # 1. Initialize isolated experiment run
                init_out=""
                if ! init_out=$(init_experiment_run "$EXP_ID" "$arm" "$persona" "$seed" "$rep"); then
                    log_error "Failed to initialize run ${run_id} (collision or error). Skipping."
                    failed_runs=$(( failed_runs + 1 ))
                    continue
                fi

                session_id=$(echo "$init_out" | awk -F '|' '{print $2}')
                run_dir=$(echo "$init_out" | awk -F '|' '{print $3}')
                s_dir=$(session_dir "$session_id")
                env_dir="${s_dir}/environment"

                # 2. Run synthetic attacker persona against isolated environment
                start_epoch=$(date +%s)
                export MIRAGE_ENV_ROOT="$env_dir"
                if ! "${MIRAGE_HOME}/attacker_sim/runner.sh" "$persona" "$session_id" --seed "$seed" --steps "$STEPS" --delay "$DELAY" >/dev/null 2>&1; then
                    log_warn "Persona execution exited with non-zero for session ${session_id}"
                fi
                end_epoch=$(date +%s)
                wall_duration=$(( end_epoch - start_epoch ))

                # 3. Finalize session lifecycle
                "${MIRAGE_HOME}/core/session.sh" end "$session_id" >/dev/null 2>&1 || true

                # 4. Compute virtual duration and metrics
                events_file=$(session_event_log "$session_id")
                virt_start_ts="null"
                virt_end_ts="null"
                virt_duration=0
                if [[ -f "$events_file" && -s "$events_file" ]]; then
                    virt_info=$(jq -r '[.[] | select(.source != "mirage")] | if length > 0 then "\(first.timestamp) \(last.timestamp)" else "null null" end' <(jq -s '.' "$events_file" 2>/dev/null || echo "[]") 2>/dev/null || echo "null null")
                    ts_1=$(awk '{print $1}' <<< "$virt_info")
                    ts_2=$(awk '{print $2}' <<< "$virt_info")
                    if [[ "$ts_1" != "null" && "$ts_2" != "null" ]]; then
                        virt_start_ts="$ts_1"
                        virt_end_ts="$ts_2"
                        v_ep1=$(date -u -d "$ts_1" +%s 2>/dev/null || echo 0)
                        v_ep2=$(date -u -d "$ts_2" +%s 2>/dev/null || echo 0)
                        if (( v_ep2 >= v_ep1 )); then
                            virt_duration=$(( v_ep2 - v_ep1 ))
                        fi
                    fi
                fi

                # Compute per-run metrics and write metrics.json
                metrics_json_out="{}"
                if [[ -x "${MIRAGE_HOME}/experiments/metrics/calculator.sh" ]]; then
                    metrics_json_out=$("${MIRAGE_HOME}/experiments/metrics/calculator.sh" "$session_id" "$run_dir" 2>/dev/null || echo "{}")
                fi

                # Update run.json record
                total_events=$(wc -l < "$(session_event_log "$session_id")" 2>/dev/null || echo 0)
                decoys_count=$(session_decoy_count "$session_id")
                end_ts=$(now_utc)
                run_json="${run_dir}/run.json"

                if [[ -f "$run_json" ]]; then
                    tmp_run=$(mktemp)
                    jq --arg end_ts "$end_ts" \
                       --argjson dur "$wall_duration" \
                       --arg virt_start "$virt_start_ts" \
                       --arg virt_end "$virt_end_ts" \
                       --argjson virt_dur "$virt_duration" \
                       --argjson ev_cnt "$total_events" \
                       --argjson dcy_cnt "$decoys_count" \
                       --argjson m_obj "$metrics_json_out" \
                       '.status = "completed" |
                        .end_wall_clock = $end_ts |
                        .duration_wall_sec = $dur |
                        .virtual_start_ts = (if $virt_start == "null" then null else $virt_start end) |
                        .virtual_end_ts = (if $virt_end == "null" then null else $virt_end end) |
                        .duration_virtual_sec = $virt_dur |
                        .total_events = $ev_cnt |
                        .decoys_count = $dcy_cnt |
                        .ai_advisor = ($m_obj.ai_advisor_breakdown // { status: "disabled", fallback_used: false, effective_strategy: "rule_based" }) |
                        .metrics = ($m_obj.summary_metrics // null)' "$run_json" > "$tmp_run"
                    mv "$tmp_run" "$run_json"
                fi

                log_info "Run ${run_id} completed (events: ${total_events}, decoys: ${decoys_count}, wall_dur: ${wall_duration}s, virt_dur: ${virt_duration}s)."
            done
        done
    done
done

# 5. Aggregate experiment metrics into CSV and JSON
if [[ -x "${MIRAGE_HOME}/experiments/metrics/aggregate.sh" ]]; then
    log_info "Aggregating experiment metrics for ${EXP_ID}..."
    "${MIRAGE_HOME}/experiments/metrics/aggregate.sh" "$EXP_ID"
fi

log_info "============================================================"
log_info " Experiment ${EXP_ID} Complete."
log_info " Completed: $(( completed_runs - failed_runs )) / ${TOTAL_RUNS} | Failed: ${failed_runs}"
log_info " Results Directory: ${MIRAGE_HOME}/results/experiments/${EXP_ID}"
log_info "============================================================"
