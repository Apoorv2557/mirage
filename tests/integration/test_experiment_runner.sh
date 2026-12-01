#!/usr/bin/env bash
# tests/integration/test_experiment_runner.sh — tests for experiment runner and persona orchestration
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

echo "=== Running test_experiment_runner.sh (Runner, Orchestration & Parity) ==="

# Clean runtime and results before test
"${MIRAGE_HOME}/scripts/clean.sh" --force >/dev/null

# ---------------------------------------------------------------------------
# Test 1: Dry-Run Mode and Matrix Calculation
# ---------------------------------------------------------------------------
test_start "Runner: Dry-run calculates matrix without execution"
dry_out=$("${MIRAGE_HOME}/experiments/runner.sh" \
    --exp-id exp_dry \
    --arms static_minimal,adaptive \
    --personas credential_hunter \
    --seeds 1001-1002 \
    --repetitions 1 \
    --dry-run 2>&1)

assert_contains "$dry_out" "Total Runs:    4" "dry-run calculates 4 total runs"
assert_contains "$dry_out" "DRY RUN MODE" "dry-run mode activated"

# Verify no files were created
exp_dir="${MIRAGE_HOME}/results/experiments/exp_dry"
if [[ ! -d "$exp_dir" ]]; then dry_clean=0; else dry_clean=1; fi
assert_eq "0" "$dry_clean" "dry-run created no directories or files"

# ---------------------------------------------------------------------------
# Test 2: Orchestration across all Three Default Arms (Parity & Execution)
# ---------------------------------------------------------------------------
test_start "Runner: Executes all three default arms with identical seed and persona"
"${MIRAGE_HOME}/experiments/runner.sh" \
    --exp-id exp_parity \
    --arms static_minimal,static_full,adaptive \
    --personas credential_hunter \
    --seeds 1001 \
    --repetitions 1 \
    --steps 6 >/dev/null

parity_base="${MIRAGE_HOME}/results/experiments/exp_parity"

# Verify all 3 run directories exist
run_min="${parity_base}/run-exp_parity-static_minimal-credential_hunter-s1001-r01"
run_full="${parity_base}/run-exp_parity-static_full-credential_hunter-s1001-r01"
run_adapt="${parity_base}/run-exp_parity-adaptive-credential_hunter-s1001-r01"

if [[ -f "${run_min}/run.json" && -f "${run_full}/run.json" && -f "${run_adapt}/run.json" ]]; then
    all_runs_exist=0
else
    all_runs_exist=1
fi
assert_eq "0" "$all_runs_exist" "all 3 experimental arm run records created"

# ---------------------------------------------------------------------------
# Test 3: Arm Decoy Parity & Adaptation Verification
# ---------------------------------------------------------------------------
test_start "Parity: Static decoys fixed; adaptive arm expands decoys"
min_decoys=$(jq '.decoys_count' "${run_min}/run.json")
full_decoys=$(jq '.decoys_count' "${run_full}/run.json")
adapt_decoys=$(jq '.decoys_count' "${run_adapt}/run.json")

assert_eq "12" "$min_decoys" "static_minimal finished with 12 seed decoys"
assert_eq "40" "$full_decoys" "static_full finished with 40 catalog decoys"

if (( adapt_decoys > 12 )); then adapt_grew=0; else adapt_grew=1; fi
assert_eq "0" "$adapt_grew" "adaptive arm generated new decoys ($adapt_decoys > 12)"

# ---------------------------------------------------------------------------
# Test 4: Run Record Schema Compliance
# ---------------------------------------------------------------------------
test_start "Schema: run.json contains all required metadata"
for field in experiment_id run_id session_id arm persona seed repetition status start_wall_clock end_wall_clock total_events decoys_count paths; do
    f_val=$(json_get "$(cat "${run_adapt}/run.json")" "$field")
    if [[ -z "$f_val" ]]; then
        missing_field="$field"
        break
    else
        missing_field=""
    fi
done
assert_eq "" "$missing_field" "run.json contains all required schema fields"

status_val=$(json_get "$(cat "${run_adapt}/run.json")" "status")
assert_eq "completed" "$status_val" "run status marked completed"

# ---------------------------------------------------------------------------
# Test 5: Strict Session Isolation & Clean Global State
# ---------------------------------------------------------------------------
test_start "Isolation: Independent run directories and clean global environment"
global_count=$(find "${MIRAGE_HOME}/runtime/environment" -type f 2>/dev/null | wc -l)
assert_eq "0" "$global_count" "global environment remains completely untouched"

# ---------------------------------------------------------------------------
# Test 6: Multi-Repetition Support (r01, r02 without collision)
# ---------------------------------------------------------------------------
test_start "Repetitions: Multi-repetition batch creates distinct runs"
"${MIRAGE_HOME}/experiments/runner.sh" \
    --exp-id exp_reps \
    --arms static_minimal \
    --personas data_thief \
    --seeds 1001 \
    --repetitions 2 \
    --steps 5 >/dev/null

rep_base="${MIRAGE_HOME}/results/experiments/exp_reps"
r1_file="${rep_base}/run-exp_reps-static_minimal-data_thief-s1001-r01/run.json"
r2_file="${rep_base}/run-exp_reps-static_minimal-data_thief-s1001-r02/run.json"

if [[ -f "$r1_file" && -f "$r2_file" ]]; then reps_exist=0; else reps_exist=1; fi
assert_eq "0" "$reps_exist" "distinct runs created for r01 and r02"

test_summary
