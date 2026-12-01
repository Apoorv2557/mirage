#!/usr/bin/env bash
# experiments/metrics/aggregate.sh — aggregates run records and metrics for an experiment into summary JSON & CSV
# Usage: aggregate.sh <experiment_id> [results_dir]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${MIRAGE_HOME:-}" ]]; then
    MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
fi

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

EXP_ID="${1:?Usage: aggregate.sh <experiment_id> [results_dir]}"
RESULTS_BASE="${2:-${MIRAGE_HOME}/results/experiments}"
EXP_DIR="${RESULTS_BASE}/${EXP_ID}"

if [[ ! -d "$EXP_DIR" ]]; then
    log_fatal "aggregate: experiment directory not found: $EXP_DIR"
fi

CSV_FILE="${EXP_DIR}/summary.csv"
JSON_FILE="${EXP_DIR}/summary.json"

# CSV Header
printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
    "experiment_id" "run_id" "session_id" "arm" "persona" "seed" "repetition" "status" \
    "duration_wall_sec" "duration_virtual_sec" "total_events" "decoys_exposed" \
    "decoy_interactions" "decoy_interaction_rate" "decoy_engagement_rate" "decoy_interaction_intensity" \
    "unique_resources" "stages_count" "mirage_attack_progression" "adaptation_count" "generated_decoys_count" \
    "generated_decoys_accessed" "adaptation_hit_rate" "adaptation_latency_sec" \
    "prediction_accuracy" "unnecessary_adaptation_rate" "attacker_identified_fake" \
    "ai_advisor_status" "fallback_used" "effective_strategy" > "$CSV_FILE"

declare -a ALL_RUNS_JSON=()

for r_dir in "${EXP_DIR}"/run-*; do
    [[ ! -d "$r_dir" ]] && continue
    r_json="${r_dir}/run.json"
    [[ ! -f "$r_json" ]] && continue

    m_json="${r_dir}/metrics.json"
    sid=$(json_get "$(cat "$r_json")" "session_id")
    if [[ ! -f "$m_json" ]]; then
        # Compute metrics if missing
        "${SCRIPT_DIR}/calculator.sh" "$sid" "$r_dir" >/dev/null 2>&1 || true
    fi

    # Read run metadata
    run_id=$(json_get "$(cat "$r_json")" "run_id")
    arm=$(json_get "$(cat "$r_json")" "arm")
    persona=$(json_get "$(cat "$r_json")" "persona")
    seed=$(json_get "$(cat "$r_json")" "seed")
    rep=$(json_get "$(cat "$r_json")" "repetition")
    status=$(json_get "$(cat "$r_json")" "status")
    wall_dur=$(json_get "$(cat "$r_json")" "duration_wall_sec")
    [[ -z "$wall_dur" ]] && wall_dur=0
    virt_dur=$(json_get "$(cat "$r_json")" "duration_virtual_sec")
    [[ -z "$virt_dur" ]] && virt_dur=0

    # Read metrics values
    if [[ -f "$m_json" ]]; then
        m_content=$(cat "$m_json")
        tot_ev=$(jq '.raw_counts.total_events // 0' <<< "$m_content")
        dec_exp=$(jq '.raw_counts.decoys_exposed // 0' <<< "$m_content")
        dec_int=$(jq '.raw_counts.decoy_interactions // 0' <<< "$m_content")
        dec_rate=$(jq '.summary_metrics.decoy_interaction_rate' <<< "$m_content")
        dec_eng=$(jq '.summary_metrics.decoy_engagement_rate' <<< "$m_content")
        dec_intense=$(jq '.summary_metrics.decoy_interaction_intensity' <<< "$m_content")
        uniq_res=$(jq '.raw_counts.unique_resources_touched // 0' <<< "$m_content")
        stg_cnt=$(jq '.raw_counts.stages_count // 0' <<< "$m_content")
        atk_prog=$(jq '.summary_metrics.mirage_attack_progression // .summary_metrics.attack_progression' <<< "$m_content")
        adapt_cnt=$(jq '.raw_counts.total_adaptations // 0' <<< "$m_content")
        gen_cnt=$(jq '.raw_counts.generated_decoys_count // 0' <<< "$m_content")
        gen_acc=$(jq '.raw_counts.generated_decoys_accessed // 0' <<< "$m_content")
        hit_rate=$(jq '.summary_metrics.adaptation_hit_rate' <<< "$m_content")
        adapt_lat=$(jq '.summary_metrics.adaptation_latency_sec' <<< "$m_content")
        pred_acc=$(jq '.summary_metrics.prediction_accuracy' <<< "$m_content")
        unnec_rate=$(jq '.summary_metrics.unnecessary_adaptation_rate' <<< "$m_content")
        flag_honey=$(jq '.summary_metrics.attacker_identified_fake // .summary_metrics.detection_flagged' <<< "$m_content")
        ai_stat=$(jq -r '.summary_metrics.ai_advisor_status // "disabled"' <<< "$m_content")
        ai_fall=$(jq '.summary_metrics.fallback_used // false' <<< "$m_content")
        ai_strat=$(jq -r '.summary_metrics.effective_strategy // "rule_based"' <<< "$m_content")
    else
        tot_ev=0; dec_exp=0; dec_int=0; dec_rate="null"; dec_eng="null"; dec_intense="null"; uniq_res=0; stg_cnt=0
        atk_prog="null"; adapt_cnt=0; gen_cnt=0; gen_acc=0; hit_rate="null"
        adapt_lat="null"; pred_acc="null"; unnec_rate="null"; flag_honey="null"
        ai_stat="disabled"; ai_fall="false"; ai_strat="rule_based"
    fi

    # Fallbacks if values are empty
    [[ -z "$dec_rate" ]] && dec_rate="null"
    [[ -z "$dec_eng" ]] && dec_eng="null"
    [[ -z "$dec_intense" ]] && dec_intense="null"
    [[ -z "$atk_prog" ]] && atk_prog="null"
    [[ -z "$hit_rate" ]] && hit_rate="null"
    [[ -z "$adapt_lat" ]] && adapt_lat="null"
    [[ -z "$pred_acc" ]] && pred_acc="null"
    [[ -z "$unnec_rate" ]] && unnec_rate="null"
    [[ -z "$flag_honey" ]] && flag_honey="null"
    [[ -z "$ai_stat" ]] && ai_stat="disabled"
    [[ -z "$ai_fall" ]] && ai_fall="false"
    [[ -z "$ai_strat" ]] && ai_strat="rule_based"

    # Append CSV row
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' \
        "$EXP_ID" "$run_id" "$sid" "$arm" "$persona" "$seed" "$rep" "$status" \
        "$wall_dur" "$virt_dur" "$tot_ev" "$dec_exp" "$dec_int" "$dec_rate" \
        "$dec_eng" "$dec_intense" "$uniq_res" "$stg_cnt" "$atk_prog" "$adapt_cnt" "$gen_cnt" "$gen_acc" \
        "$hit_rate" "$adapt_lat" "$pred_acc" "$unnec_rate" "$flag_honey" \
        "$ai_stat" "$ai_fall" "$ai_strat" >> "$CSV_FILE"

    # Collect for JSON
    run_entry=$(jq -c -n \
        --arg exp_id "$EXP_ID" \
        --arg run_id "$run_id" \
        --arg sid "$sid" \
        --arg arm "$arm" \
        --arg persona "$persona" \
        --argjson seed "$seed" \
        --argjson rep "$rep" \
        --arg status "$status" \
        --argjson wall_dur "$wall_dur" \
        --argjson virt_dur "$virt_dur" \
        --argjson tot_ev "$tot_ev" \
        --argjson dec_exp "$dec_exp" \
        --argjson dec_int "$dec_int" \
        --argjson dec_rate "$dec_rate" \
        --argjson dec_eng "$dec_eng" \
        --argjson dec_intense "$dec_intense" \
        --argjson uniq_res "$uniq_res" \
        --argjson stg_cnt "$stg_cnt" \
        --argjson atk_prog "$atk_prog" \
        --argjson adapt_cnt "$adapt_cnt" \
        --argjson gen_cnt "$gen_cnt" \
        --argjson gen_acc "$gen_acc" \
        --argjson hit_rate "$hit_rate" \
        --argjson adapt_lat "$adapt_lat" \
        --argjson pred_acc "$pred_acc" \
        --argjson unnec_rate "$unnec_rate" \
        --argjson flag_honey "$flag_honey" \
        --arg ai_stat "$ai_stat" \
        --argjson ai_fall "$ai_fall" \
        --arg ai_strat "$ai_strat" \
        '{
            experiment_id: $exp_id,
            run_id: $run_id,
            session_id: $sid,
            arm: $arm,
            persona: $persona,
            seed: $seed,
            repetition: $rep,
            status: $status,
            duration_wall_sec: $wall_dur,
            duration_virtual_sec: $virt_dur,
            ai_advisor: {
                status: $ai_stat,
                fallback_used: $ai_fall,
                effective_strategy: $ai_strat
            },
            metrics: {
                total_events: $tot_ev,
                decoys_exposed: $dec_exp,
                decoy_interactions: $dec_int,
                decoy_interaction_rate: $dec_rate,
                decoy_engagement_rate: $dec_eng,
                decoy_interaction_intensity: $dec_intense,
                decoy_effectiveness: $dec_intense,
                unique_resources: $uniq_res,
                stages_count: $stg_cnt,
                mirage_attack_progression: $atk_prog,
                attack_progression: $atk_prog,
                adaptation_count: $adapt_cnt,
                generated_decoys_count: $gen_cnt,
                generated_decoys_accessed: $gen_acc,
                adaptation_hit_rate: $hit_rate,
                adaptation_latency_sec: $adapt_lat,
                prediction_accuracy: $pred_acc,
                unnecessary_adaptation_rate: $unnec_rate,
                attacker_identified_fake: $flag_honey,
                flagged_as_honeypot: $flag_honey
            }
        }')
    ALL_RUNS_JSON+=("$run_entry")
done

# Build experiment-level summary JSON with per-arm aggregates
runs_array_json=$(printf '%s\n' "${ALL_RUNS_JSON[@]}" | jq -s '.')

jq -n \
    --arg exp_id "$EXP_ID" \
    --arg generated_at "$(now_utc)" \
    --argjson runs "$runs_array_json" '
def calc_mean(field):
    [ .[] | select(.status == "completed") | (.metrics[field] // .[field]) | select(. != null and type == "number") ] as $valid |
    if ($valid | length) > 0 then
        ((($valid | add) / ($valid | length) * 10000 | round) / 10000)
    else
        null
    end;

def calc_attacker_identification_rate:
    [ .[] | select(.status == "completed" and .persona == "fingerprinter") ] as $f_runs |
    [ $f_runs[] | select(.metrics.attacker_identified_fake != null) ] as $eval_runs |
    [ $eval_runs[] | select(.metrics.attacker_identified_fake == true) ] as $pos_runs |
    {
        fingerprinter_runs: ($f_runs | length),
        evaluated_runs: ($eval_runs | length),
        identified_fake_runs: ($pos_runs | length),
        attacker_decoy_identification_rate: (if ($eval_runs | length) > 0 then
            ((($pos_runs | length) / ($eval_runs | length) * 10000 | round) / 10000)
        else
            null
        end),
        detection_rate: (if ($eval_runs | length) > 0 then
            ((($pos_runs | length) / ($eval_runs | length) * 10000 | round) / 10000)
        else
            null
        end)
    };

def calc_ai_summary:
    [ .[] | select(.status == "completed") ] as $c_runs |
    {
        total_runs: ($c_runs | length),
        ai_recommended_runs: ([ $c_runs[] | select(.ai_advisor.effective_strategy == "ai_recommended") ] | length),
        fallback_runs: ([ $c_runs[] | select(.ai_advisor.fallback_used == true) ] | length),
        rule_based_runs: ([ $c_runs[] | select(.ai_advisor.effective_strategy == "rule_based") ] | length)
    };

($runs | length) as $total_runs |
([ $runs[] | select(.status == "completed") ] | length) as $successful_runs |
([ $runs[] | select(.status != "completed") ] | length) as $failed_runs |

# Group by arm
($runs | group_by(.arm)) as $by_arm |

[
    $by_arm[] | {
        arm: .[0].arm,
        runs_count: (length),
        metrics_mean: {
            decoy_interaction_rate: calc_mean("decoy_interaction_rate"),
            decoy_engagement_rate: calc_mean("decoy_engagement_rate"),
            decoy_interaction_intensity: calc_mean("decoy_interaction_intensity"),
            decoy_effectiveness: calc_mean("decoy_interaction_intensity"),
            adaptation_hit_rate: calc_mean("adaptation_hit_rate"),
            adaptation_latency_sec: calc_mean("adaptation_latency_sec"),
            prediction_accuracy: calc_mean("prediction_accuracy"),
            unnecessary_adaptation_rate: calc_mean("unnecessary_adaptation_rate"),
            unique_resources: calc_mean("unique_resources"),
            mirage_attack_progression: calc_mean("mirage_attack_progression"),
            attack_progression: calc_mean("attack_progression"),
            adaptation_count: calc_mean("adaptation_count"),
            decoys_exposed: calc_mean("decoys_exposed"),
            duration_virtual_sec: calc_mean("duration_virtual_sec")
        },
        ai_advisor_summary: calc_ai_summary,
        attacker_decoy_identification: calc_attacker_identification_rate,
        detection_summary: calc_attacker_identification_rate
    }
] as $arm_summaries |

{
    schema_version: 1,
    experiment_id: $exp_id,
    generated_at: $generated_at,
    total_runs: $total_runs,
    successful_runs: $successful_runs,
    failed_runs: $failed_runs,
    arms_summary: $arm_summaries,
    runs: $runs
}' > "$JSON_FILE"

log_info "Aggregated metrics written to:"
log_info "  CSV:  ${CSV_FILE}"
log_info "  JSON: ${JSON_FILE}"
