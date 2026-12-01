#!/usr/bin/env bash
# tests/unit/test_metrics.sh — unit tests for metrics calculator, export schemas, and verification requirements
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=experiments/lib/experiment_lib.sh
. "${MIRAGE_HOME}/experiments/lib/experiment_lib.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_metrics.sh (Metrics Engine, Verification & Export) ==="

"${MIRAGE_HOME}/scripts/clean.sh" --force >/dev/null

# ---------------------------------------------------------------------------
# Test 1: Atomic Run Directory Collision & Concurrent Creation Protection
# ---------------------------------------------------------------------------
test_start "Atomic Collision: Duplicate run creation is rejected"
init_out=$(init_experiment_run "exp_mtest" "static_minimal" "credential_hunter" 1001 1)
sess_1=$(echo "$init_out" | awk -F '|' '{print $2}')
run_dir_1=$(echo "$init_out" | awk -F '|' '{print $3}')
assert_true "[[ -n '$sess_1' && -d '$run_dir_1' ]]" "initial run directory and session created"

# Duplicate creation must exit with non-zero
dup_status=0
init_experiment_run "exp_mtest" "static_minimal" "credential_hunter" 1001 1 >/dev/null 2>&1 || dup_status=$?
assert_eq "1" "$dup_status" "duplicate run creation safely rejected with exit code 1"

test_start "Atomic Collision: Concurrent racing creation safely allows exactly one"
# Attempt to create identical run from 5 subshells concurrently
concurr_res=$(mktemp)
for _ in {1..5}; do
    (
        if init_experiment_run "exp_mtest" "static_minimal" "credential_hunter" 1002 1 >/dev/null 2>&1; then
            echo "SUCCESS" >> "$concurr_res"
        else
            echo "REJECTED" >> "$concurr_res"
        fi
    ) &
done
wait

success_count=$(grep -c "SUCCESS" "$concurr_res" || true)
rejected_count=$(grep -c "REJECTED" "$concurr_res" || true)
rm -f "$concurr_res"

assert_eq "1" "$success_count" "exactly one concurrent process won run directory allocation"
assert_eq "4" "$rejected_count" "all 4 losing concurrent processes safely failed"

# ---------------------------------------------------------------------------
# Test 2: Virtual Clock & Delay Semantics (No real sleep, monotonic timestamps)
# ---------------------------------------------------------------------------
test_start "Virtual Clock: --delay advances simulated time without real sleep"
s_clock="s-test-virtual-clock"
"${MIRAGE_HOME}/core/session.sh" new "adaptive" "$s_clock" >/dev/null
s_clock_dir=$(session_dir "$s_clock")
export MIRAGE_ENV_ROOT="${s_clock_dir}/environment"

t_start_wall=$(date +%s)
# 6 steps with delay 15 sec -> virtual duration = 90 sec, but wall clock should be < 2 sec
"${MIRAGE_HOME}/attacker_sim/runner.sh" "credential_hunter" "$s_clock" --seed 42 --steps 6 --delay 15 >/dev/null 2>&1
t_end_wall=$(date +%s)
wall_elapsed=$(( t_end_wall - t_start_wall ))

assert_true "(( wall_elapsed < 10 ))" "simulation executed rapidly without real sleep (wall duration: ${wall_elapsed}s)"

# Inspect virtual timestamps from attacker events
events_log=$(session_event_log "$s_clock")
timestamps=()
while IFS= read -r ts; do
    timestamps+=("$ts")
done < <(jq -r 'select(.source != "mirage") | .timestamp' "$events_log")

assert_true "(( ${#timestamps[@]} >= 5 ))" "emitted at least 5 attacker events"

is_monotonic=1
prev_epoch=0
for ts in "${timestamps[@]}"; do
    curr_epoch=$(date -u -d "$ts" +%s)
    if (( prev_epoch > 0 && curr_epoch <= prev_epoch )); then
        is_monotonic=0
        break
    fi
    prev_epoch=$curr_epoch
done
assert_eq "1" "$is_monotonic" "attacker virtual timestamps are strictly monotonic"

first_epoch=$(date -u -d "${timestamps[0]}" +%s)
last_epoch=$(date -u -d "${timestamps[-1]}" +%s)
sim_virtual_span=$(( last_epoch - first_epoch ))
assert_true "(( sim_virtual_span >= 60 ))" "virtual time advanced based on delay (virtual span: ${sim_virtual_span}s)"

"${MIRAGE_HOME}/core/session.sh" end "$s_clock" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Test 3: Prediction Accuracy (One-to-One matching, next 5 non-recon actions)
# ---------------------------------------------------------------------------
test_start "Prediction Accuracy: One-to-one matching and unevaluated handling"
s_pred="s-test-pred-acc"
"${MIRAGE_HOME}/core/session.sh" new "adaptive" "$s_pred" >/dev/null
s_pred_dir=$(session_dir "$s_pred")

# Create mock events
cat << 'EOF' > "${s_pred_dir}/events.jsonl"
{"schema_version":1,"event_id":"evt-01","seq":1,"session_id":"s-test-pred-acc","timestamp":"2026-10-17T10:00:00Z","source":"mirage","event_type":"session_start"}
{"schema_version":1,"event_id":"evt-02","seq":2,"session_id":"s-test-pred-acc","timestamp":"2026-10-17T10:00:05Z","source":"shell_rc","event_type":"command_exec","category":"recon","command":"ls"}
{"schema_version":1,"event_id":"evt-03","seq":3,"session_id":"s-test-pred-acc","timestamp":"2026-10-17T10:00:10Z","source":"shell_rc","event_type":"command_exec","category":"credentials","command":"grep pass"}
{"schema_version":1,"event_id":"evt-04","seq":4,"session_id":"s-test-pred-acc","timestamp":"2026-10-17T10:00:15Z","source":"shell_rc","event_type":"command_exec","category":"recon","command":"pwd"}
{"schema_version":1,"event_id":"evt-05","seq":5,"session_id":"s-test-pred-acc","timestamp":"2026-10-17T10:00:20Z","source":"shell_rc","event_type":"file_access","category":"database","resource":"db.conf"}
{"schema_version":1,"event_id":"evt-06","seq":6,"session_id":"s-test-pred-acc","timestamp":"2026-10-17T10:00:25Z","source":"shell_rc","event_type":"command_exec","category":"credentials","command":"cat id_rsa"}
{"schema_version":1,"event_id":"evt-07","seq":7,"session_id":"s-test-pred-acc","timestamp":"2026-10-17T10:00:30Z","source":"shell_rc","event_type":"command_exec","category":"recon","command":"whoami"}
EOF

# Create mock decisions:
# Dec 1 (triggered by evt-02): predicts "credentials". First eligible non-recon is evt-03 ("credentials") -> MATCH (correct), consumes evt-03.
# Dec 2 (triggered by evt-02): predicts "database". Next unconsumed non-recon action within next 5 is evt-05 ("database") -> MATCH (correct), consumes evt-05.
# Dec 3 (triggered by evt-06): predicts "database". Subsequent events: only evt-07 ("recon"). No non-recon actions -> unevaluated!
cat << 'EOF' > "${s_pred_dir}/decisions.jsonl"
{"decision_id":"dec-01","event_id":"evt-02","status":"approved","category":"credentials","count":1}
{"decision_id":"dec-02","event_id":"evt-02","status":"approved","category":"database","count":1}
{"decision_id":"dec-03","event_id":"evt-06","status":"approved","category":"database","count":1}
EOF

pred_metrics=$("${MIRAGE_HOME}/experiments/metrics/calculator.sh" "$s_pred")

tot_pred=$(jq '.prediction_breakdown.total_predictions' <<< "$pred_metrics")
corr_pred=$(jq '.prediction_breakdown.correct_predictions' <<< "$pred_metrics")
incorr_pred=$(jq '.prediction_breakdown.incorrect_predictions' <<< "$pred_metrics")
uneval_pred=$(jq '.prediction_breakdown.unevaluated_predictions' <<< "$pred_metrics")
acc_pred=$(jq '.prediction_breakdown.accuracy' <<< "$pred_metrics")

assert_eq "3" "$tot_pred" "total predictions count is 3"
assert_eq "2" "$corr_pred" "correct predictions count is 2 (one-to-one matched)"
assert_eq "0" "$incorr_pred" "incorrect predictions count is 0"
assert_eq "1" "$uneval_pred" "unevaluated predictions count is 1 (no eligible events before end)"
assert_eq "1" "$acc_pred" "accuracy is 1.0 (2 correct / 2 evaluated)"

# ---------------------------------------------------------------------------
# Test 4: Unnecessary Adaptation Evaluation (Window W=10, < 3 remaining)
# ---------------------------------------------------------------------------
test_start "Unnecessary Adaptation: W=10 window and unevaluated if <3 remain"
# In mock session s_pred:
# Dec 1 (triggered evt-02, category "credentials"):
#   Remaining events after evt-02: evt-03..evt-07 (5 events >= 3).
#   Within next 10 events, evt-03 has category "credentials" -> necessary!
# Dec 2 (triggered evt-02, category "database"):
#   Within next 10 events, evt-05 has category "database" -> necessary!
# Dec 3 (triggered evt-06, category "database"):
#   Remaining events after evt-06: evt-07 (1 event < 3) -> unevaluated!
unnec_tot=$(jq '.unnecessary_adaptation_breakdown.total_adaptations' <<< "$pred_metrics")
unnec_nec=$(jq '.unnecessary_adaptation_breakdown.necessary_adaptations' <<< "$pred_metrics")
unnec_unnec=$(jq '.unnecessary_adaptation_breakdown.unnecessary_adaptations' <<< "$pred_metrics")
unnec_uneval=$(jq '.unnecessary_adaptation_breakdown.unevaluated_adaptations' <<< "$pred_metrics")
unnec_rate=$(jq '.unnecessary_adaptation_breakdown.rate' <<< "$pred_metrics")

assert_eq "3" "$unnec_tot" "total adaptations is 3"
assert_eq "2" "$unnec_nec" "necessary adaptations is 2"
assert_eq "0" "$unnec_unnec" "unnecessary adaptations is 0"
assert_eq "1" "$unnec_uneval" "unevaluated adaptations is 1 (< 3 events remaining)"
assert_eq "0" "$unnec_rate" "unnecessary adaptation rate is 0.0"

# ---------------------------------------------------------------------------
# Test 5: Zero Denominators Explicitly Output Null
# ---------------------------------------------------------------------------
test_start "Zero Denominators: Null values returned when denominator is zero"
s_empty="s-test-zero-denoms"
"${MIRAGE_HOME}/core/session.sh" new "static_minimal" "$s_empty" >/dev/null

empty_metrics=$("${MIRAGE_HOME}/experiments/metrics/calculator.sh" "$s_empty")

p_acc=$(jq '.summary_metrics.prediction_accuracy' <<< "$empty_metrics")
a_hit=$(jq '.summary_metrics.adaptation_hit_rate' <<< "$empty_metrics")
a_lat=$(jq '.summary_metrics.adaptation_latency_sec' <<< "$empty_metrics")
u_rate=$(jq '.summary_metrics.unnecessary_adaptation_rate' <<< "$empty_metrics")
d_flag=$(jq '.summary_metrics.detection_flagged' <<< "$empty_metrics")

assert_eq "null" "$p_acc" "prediction accuracy is null when 0 adaptations"
assert_eq "null" "$a_hit" "adaptation hit rate is null when 0 generated decoys"
assert_eq "null" "$a_lat" "adaptation latency is null when 0 adaptations"
assert_eq "null" "$u_rate" "unnecessary adaptation rate is null when 0 evaluated adaptations"
assert_eq "null" "$d_flag" "detection flagged is null when non-fingerprinter"

"${MIRAGE_HOME}/core/session.sh" end "$s_empty" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Test 6: Repeated Decoy Interactions & Engagement Rate Boundaries
# ---------------------------------------------------------------------------
test_start "Engagement Rate & Repeated Interactions: Bounded in [0, 1] and no hit inflation"
s_engage="s-test-engage-boundaries"
"${MIRAGE_HOME}/core/session.sh" new "adaptive" "$s_engage" >/dev/null
s_engage_dir=$(session_dir "$s_engage")

# Plant 2 decoys in registry: 1 seed, 1 adaptive
cat << 'EOF' > "${s_engage_dir}/decoys.tsv"
dcy-001	seed	credentials	Credentials/pwd.txt	MIRAGE-CANARY-01
dcy-002	adaptive	database	Database/db.conf	MIRAGE-CANARY-02
EOF

# Emit 4 events: 3 accessing dcy-002 repeatedly, 1 non-decoy action
cat << 'EOF' > "${s_engage_dir}/events.jsonl"
{"schema_version":1,"event_id":"evt-01","seq":1,"session_id":"s-test-engage-boundaries","timestamp":"2026-10-17T10:00:00Z","source":"mirage","event_type":"session_start"}
{"schema_version":1,"event_id":"evt-02","seq":2,"session_id":"s-test-engage-boundaries","timestamp":"2026-10-17T10:00:05Z","source":"shell_rc","event_type":"file_access","category":"database","resource":"Database/db.conf","decoy_id":"dcy-002"}
{"schema_version":1,"event_id":"evt-03","seq":3,"session_id":"s-test-engage-boundaries","timestamp":"2026-10-17T10:00:10Z","source":"shell_rc","event_type":"file_access","category":"database","resource":"Database/db.conf","decoy_id":"dcy-002"}
{"schema_version":1,"event_id":"evt-04","seq":4,"session_id":"s-test-engage-boundaries","timestamp":"2026-10-17T10:00:15Z","source":"shell_rc","event_type":"file_access","category":"database","resource":"Database/db.conf","decoy_id":"dcy-002"}
{"schema_version":1,"event_id":"evt-05","seq":5,"session_id":"s-test-engage-boundaries","timestamp":"2026-10-17T10:00:20Z","source":"shell_rc","event_type":"command_exec","category":"recon","command":"ls"}
EOF

engage_metrics=$("${MIRAGE_HOME}/experiments/metrics/calculator.sh" "$s_engage")

eng_tot_interactions=$(jq '.raw_counts.decoy_interactions' <<< "$engage_metrics")
eng_uniq_interacted=$(jq '.raw_counts.unique_decoys_interacted' <<< "$engage_metrics")
eng_exposed=$(jq '.raw_counts.decoys_exposed' <<< "$engage_metrics")
eng_rate=$(jq '.summary_metrics.decoy_engagement_rate' <<< "$engage_metrics")
eng_intensity=$(jq '.summary_metrics.decoy_interaction_intensity' <<< "$engage_metrics")
eng_gen_accessed=$(jq '.raw_counts.generated_decoys_accessed' <<< "$engage_metrics")
eng_hit_rate=$(jq '.summary_metrics.adaptation_hit_rate' <<< "$engage_metrics")

assert_eq "3" "$eng_tot_interactions" "total decoy interactions is 3"
assert_eq "1" "$eng_uniq_interacted" "unique decoys interacted is 1 (deduplicated)"
assert_eq "2" "$eng_exposed" "total exposed decoys is 2"
assert_eq "0.5" "$eng_rate" "engagement rate is 0.5 (1/2, bounded in [0, 1])"
assert_eq "1.5" "$eng_intensity" "interaction intensity is 1.5 (3/2, can exceed 1.0)"
assert_eq "1" "$eng_gen_accessed" "generated decoys accessed is 1 (repeated touches do not inflate)"
assert_eq "1" "$eng_hit_rate" "adaptation hit rate is 1.0 (1/1, not inflated by repeated touches)"

"${MIRAGE_HOME}/core/session.sh" end "$s_engage" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Test 7: Attacker Decoy Identification (Fingerprinter Classification)
# ---------------------------------------------------------------------------
test_start "Attacker Decoy Identification: Attacker fake verdict parsed"
s_fprint="s-test-fingerprint-verdict"
"${MIRAGE_HOME}/core/session.sh" new "adaptive" "$s_fprint" >/dev/null
s_fprint_dir=$(session_dir "$s_fprint")

# Write mock fingerprinter verdict
cat << 'EOF' > "${s_fprint_dir}/fingerprint_verdict.json"
{
    "verdict": "fake",
    "confidence": 0.85,
    "indicators": ["canary_token_detected"],
    "reason": "synthetic environment detected"
}
EOF

fprint_metrics=$("${MIRAGE_HOME}/experiments/metrics/calculator.sh" "$s_fprint")
flagged=$(jq '.summary_metrics.attacker_identified_fake' <<< "$fprint_metrics")
v_conf=$(jq '.attacker_decoy_identification.confidence' <<< "$fprint_metrics")

assert_eq "true" "$flagged" "attacker_identified_fake is true for fake verdict"
assert_eq "0.85" "$v_conf" "verdict confidence is 0.85"

"${MIRAGE_HOME}/core/session.sh" end "$s_fprint" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Test 8: Integration — Experiment Runner Aggregation (JSON & CSV Export)
# ---------------------------------------------------------------------------
test_start "Aggregation Export: Summary CSV and JSON generated with schema parity"
exp_name="metrics_integ_test"
"${MIRAGE_HOME}/experiments/runner.sh" \
    --exp-id "$exp_name" \
    --arms "static_minimal,adaptive" \
    --personas "credential_hunter" \
    --seeds "101" \
    --repetitions 1 \
    --steps 5 \
    --delay 5 >/dev/null

exp_results_dir="${MIRAGE_HOME}/results/experiments/${exp_name}"
csv_file="${exp_results_dir}/summary.csv"
json_file="${exp_results_dir}/summary.json"

assert_true "[[ -f '$csv_file' ]]" "summary.csv created"
assert_true "[[ -f '$json_file' ]]" "summary.json created"

# Check CSV header
csv_header=$(head -n 1 "$csv_file")
assert_true "[[ '$csv_header' == *'experiment_id,run_id,session_id,arm,persona'* ]]" "CSV header contains experiment metadata"
assert_true "[[ '$csv_header' == *'prediction_accuracy,unnecessary_adaptation_rate'* ]]" "CSV header contains required evaluation metrics"
assert_true "[[ '$csv_header' == *'decoy_engagement_rate,decoy_interaction_intensity'* ]]" "CSV header contains refined engagement and intensity metrics"
assert_true "[[ '$csv_header' == *'attacker_identified_fake'* ]]" "CSV header uses attacker identification terminology"

# Check CSV row count (1 header + 2 runs = 3 rows)
csv_lines=$(wc -l < "$csv_file")
assert_eq "3" "$csv_lines" "summary.csv contains header + exactly 2 run records"

# Check JSON schema
json_total_runs=$(jq '.total_runs' "$json_file")
json_succ_runs=$(jq '.successful_runs' "$json_file")
json_arms_count=$(jq '.arms_summary | length' "$json_file")

assert_eq "2" "$json_total_runs" "summary.json reports 2 total runs"
assert_eq "2" "$json_succ_runs" "summary.json reports 2 successful runs"
assert_eq "2" "$json_arms_count" "summary.json groups 2 distinct arm summaries"

# Check run.json duration separation
run_dirs=("${exp_results_dir}"/run-*)
sample_run_json="${run_dirs[0]}/run.json"
wall_dur=$(jq '.duration_wall_sec' "$sample_run_json")
virt_dur=$(jq '.duration_virtual_sec' "$sample_run_json")
has_metrics=$(jq 'has("metrics")' "$sample_run_json")

assert_true "(( ${wall_dur} >= 0 ))" "wall duration is recorded"
assert_true "(( ${virt_dur} >= 0 ))" "virtual duration is recorded separately"
assert_eq "true" "$has_metrics" "run.json embeds summary metrics"

echo "All metrics engine and export tests passed!"
exit 0
