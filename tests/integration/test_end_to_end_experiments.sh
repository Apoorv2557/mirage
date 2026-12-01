#!/usr/bin/env bash
# tests/integration/test_end_to_end_experiments.sh — end-to-end multi-arm experiment validation
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_end_to_end_experiments.sh (End-to-End Multi-Arm Validation) ==="

"${MIRAGE_HOME}/scripts/clean.sh" --force >/dev/null

exp_id="exp_e2e_full"

# ---------------------------------------------------------------------------
# Test 1: Full 3-Arm Matrix Run with Attacker Personas
# ---------------------------------------------------------------------------
test_start "E2E: Execute 3-arm experiment matrix with multiple personas"

"${MIRAGE_HOME}/experiments/runner.sh" \
    --exp-id "$exp_id" \
    --arms "static_minimal,static_full,adaptive" \
    --personas "credential_hunter,fingerprinter" \
    --seeds "2001" \
    --repetitions 1 \
    --steps 6 \
    --delay 5 >/dev/null

exp_dir="${MIRAGE_HOME}/results/experiments/${exp_id}"
csv_file="${exp_dir}/summary.csv"
json_file="${exp_dir}/summary.json"

assert_true "[[ -d '$exp_dir' ]]" "experiment results directory exists"
assert_true "[[ -f '$csv_file' ]]" "summary.csv exists"
assert_true "[[ -f '$json_file' ]]" "summary.json exists"

# ---------------------------------------------------------------------------
# Test 2: Run Count & Export Schema Parity
# ---------------------------------------------------------------------------
test_start "E2E: CSV and JSON summary schema parity"

# 3 arms * 2 personas = 6 runs. CSV should have 1 header + 6 data rows = 7 lines.
csv_rows=$(wc -l < "$csv_file")
assert_eq "7" "$csv_rows" "summary.csv has header + 6 completed run records"

tot_runs=$(jq '.total_runs' "$json_file")
succ_runs=$(jq '.successful_runs' "$json_file")
fail_runs=$(jq '.failed_runs' "$json_file")
num_arms=$(jq '.arms_summary | length' "$json_file")

assert_eq "6" "$tot_runs" "summary.json reports 6 total runs"
assert_eq "6" "$succ_runs" "summary.json reports 6 successful runs"
assert_eq "0" "$fail_runs" "summary.json reports 0 failed runs"
assert_eq "3" "$num_arms" "summary.json contains summaries for all 3 arms"

# ---------------------------------------------------------------------------
# Test 3: Arm Comparison & Decoy Exposure Parity (Hypothesis H2)
# ---------------------------------------------------------------------------
test_start "E2E: Arm decoy budgets and adaptation differences"

# Read mean exposed decoys per arm from JSON summary
d_static_min=$(jq '.arms_summary[] | select(.arm == "static_minimal") | .metrics_mean.decoys_exposed' "$json_file")
d_static_full=$(jq '.arms_summary[] | select(.arm == "static_full") | .metrics_mean.decoys_exposed' "$json_file")
d_adaptive=$(jq '.arms_summary[] | select(.arm == "adaptive") | .metrics_mean.decoys_exposed' "$json_file")

assert_eq "12" "$d_static_min" "static_minimal maintains exactly 12 decoys"
assert_eq "40" "$d_static_full" "static_full maintains exactly 40 decoys"
assert_true "(( $(awk 'BEGIN{print ('"$d_adaptive"' > 12 && '"$d_adaptive"' < 40)}') ))" "adaptive exposes fewer decoys than static_full while adapting (H2)"

# ---------------------------------------------------------------------------
# Test 4: Rule-Based Adaptive Evaluation Parity
# ---------------------------------------------------------------------------
test_start "E2E: Adaptive arm records deterministic rule_based runs"

rule_runs=$(jq '.arms_summary[] | select(.arm == "adaptive") | .ai_advisor_summary.rule_based_runs' "$json_file")
assert_eq "2" "$rule_runs" "adaptive arm records rule_based runs"

# ---------------------------------------------------------------------------
# Test 5: Attacker Decoy Identification (Fingerprinter-only evaluation)
# ---------------------------------------------------------------------------
test_start "E2E: Attacker decoy identification evaluated on fingerprinter runs"

fprint_runs=$(jq '.arms_summary[0].attacker_decoy_identification.fingerprinter_runs' "$json_file")
assert_eq "1" "$fprint_runs" "each arm had exactly 1 fingerprinter run"

# Verify non-fingerprinter run has null identification in run record
cred_run_sample=$(jq '.runs[] | select(.persona == "credential_hunter") | .metrics.attacker_identified_fake' "$json_file" | head -n 1)
assert_eq "null" "$cred_run_sample" "credential hunter run reports null for attacker identification"

# ---------------------------------------------------------------------------
# Test 6: Strict Run Isolation & Zero Global Pollution
# ---------------------------------------------------------------------------
test_start "E2E: Strict run isolation and no global pollution"

# Check that runtime environment has zero rogue files
global_env="${MIRAGE_HOME}/runtime/environment"
global_env_files=$(find "$global_env" -mindepth 1 2>/dev/null | wc -l)
assert_eq "0" "$global_env_files" "global runtime environment remains completely clean"

# Check that every run has an independent session directory and metrics.json
for r_dir in "${exp_dir}"/run-*; do
    assert_true "[[ -f '${r_dir}/run.json' ]]" "run record exists in $r_dir"
    assert_true "[[ -f '${r_dir}/metrics.json' ]]" "metrics record exists in $r_dir"
done

echo "All end-to-end experiment validation tests passed!"
exit 0
