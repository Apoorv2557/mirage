#!/usr/bin/env bash
# tests/unit/test_experiment_arms.sh — unit tests for 4-arm experiment setup and isolation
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

echo "=== Running test_experiment_arms.sh (4-Arm Initialization & Isolation) ==="

# Clean runtime and results before test
"${MIRAGE_HOME}/scripts/clean.sh" --force >/dev/null

# ---------------------------------------------------------------------------
# Test 1: Arm Normalization & Run ID Formatting
# ---------------------------------------------------------------------------
test_start "Arms: Normalization maps aliases correctly"
assert_eq "static_minimal" "$(normalize_arm static-minimal)" "maps static-minimal"
assert_eq "static_full" "$(normalize_arm static_full)" "maps static_full"
assert_eq "adaptive" "$(normalize_arm rule-adaptive)" "maps rule-adaptive"
assert_eq "ai_adaptive" "$(normalize_arm ai-adaptive)" "maps ai-adaptive"

test_start "Run ID: Deterministic formatting"
expected_run_id="run-exp01-static_minimal-credential_hunter-s1001-r01"
actual_run_id=$(generate_experiment_run_id "exp01" "static-minimal" "credential_hunter" 1001 1)
assert_eq "$expected_run_id" "$actual_run_id" "run ID formatted correctly"

# ---------------------------------------------------------------------------
# Test 2: Arm A — Static-Minimal (12 seed decoys, adaptation rejected)
# ---------------------------------------------------------------------------
test_start "Arm A (Static-Minimal): 12 seed decoys, no adaptation"
exp_init_out=$(init_experiment_run "exp_arms" "static_minimal" "credential_hunter" 1001 1)
# shellcheck disable=SC2034
run_id_a=$(echo "$exp_init_out" | awk -F '|' '{print $1}')
sess_a=$(echo "$exp_init_out" | awk -F '|' '{print $2}')
run_dir_a=$(echo "$exp_init_out" | awk -F '|' '{print $3}')

decoy_count_a=$(session_decoy_count "$sess_a")
assert_eq "12" "$decoy_count_a" "static_minimal has exactly 12 seed decoys"

# Test policy controller rejection for static_minimal
fake_state='{"ts":"2026-10-17T10:00:10Z","session_id":"'$sess_a'","last_event_id":"evt-000002","risk_score":70,"context_dir":"Credentials","interest":{"credentials":50.0},"recent":{"credentials":1},"top":["credentials"]}'
dec_json=$("${MIRAGE_HOME}/policy/controller.sh" "$sess_a" <<< "$fake_state" || true)
dec_status=$(json_get "$dec_json" "status" 2>/dev/null || echo "none")
assert_eq "rejected" "$dec_status" "policy controller rejects adaptation for static_minimal"

# ---------------------------------------------------------------------------
# Test 3: Arm B — Static-Full (40 decoys total, adaptation rejected)
# ---------------------------------------------------------------------------
test_start "Arm B (Static-Full): 40 total decoys (12 seed + 28 catalog)"
exp_init_out_b=$(init_experiment_run "exp_arms" "static_full" "credential_hunter" 1001 1)
sess_b=$(echo "$exp_init_out_b" | awk -F '|' '{print $2}')

decoy_count_b=$(session_decoy_count "$sess_b")
assert_eq "40" "$decoy_count_b" "static_full has exactly 40 decoys (12 seed + 28 catalog)"

dec_json_b=$("${MIRAGE_HOME}/policy/controller.sh" "$sess_b" <<< "$fake_state" || true)
dec_status_b=$(json_get "$dec_json_b" "status" 2>/dev/null || echo "none")
assert_eq "rejected" "$dec_status_b" "policy controller rejects adaptation for static_full"

# ---------------------------------------------------------------------------
# Test 4: Arm C — Rule-Based Adaptive (12 seeds, adaptation approved)
# ---------------------------------------------------------------------------
test_start "Arm C (Rule-Adaptive): 12 seeds, permits adaptation"
exp_init_out_c=$(init_experiment_run "exp_arms" "adaptive" "credential_hunter" 1001 1)
sess_c=$(echo "$exp_init_out_c" | awk -F '|' '{print $2}')

decoy_count_c=$(session_decoy_count "$sess_c")
assert_eq "12" "$decoy_count_c" "adaptive has 12 initial seed decoys"

fake_state_c='{"ts":"2026-10-17T10:00:10Z","session_id":"'$sess_c'","last_event_id":"evt-000002","risk_score":70,"context_dir":"Credentials","interest":{"credentials":50.0},"recent":{"credentials":1},"top":["credentials"]}'
dec_json_c=$("${MIRAGE_HOME}/policy/controller.sh" "$sess_c" <<< "$fake_state_c" || true)
dec_status_c=$(json_get "$dec_json_c" "status" 2>/dev/null || echo "none")
assert_eq "approved" "$dec_status_c" "policy controller approves adaptation for adaptive arm"

# ---------------------------------------------------------------------------
# Test 5: Arm D — AI-Assisted Adaptive (12 seeds, permits adaptation)
# ---------------------------------------------------------------------------
test_start "Arm D (AI-Adaptive): 12 seeds, permits adaptation"
exp_init_out_d=$(init_experiment_run "exp_arms" "ai_adaptive" "credential_hunter" 1001 1)
sess_d=$(echo "$exp_init_out_d" | awk -F '|' '{print $2}')

decoy_count_d=$(session_decoy_count "$sess_d")
assert_eq "12" "$decoy_count_d" "ai_adaptive has 12 initial seed decoys"

fake_state_d='{"ts":"2026-10-17T10:00:10Z","session_id":"'$sess_d'","last_event_id":"evt-000002","risk_score":70,"context_dir":"Credentials","interest":{"credentials":50.0},"recent":{"credentials":1},"top":["credentials"]}'
dec_json_d=$("${MIRAGE_HOME}/policy/controller.sh" "$sess_d" <<< "$fake_state_d" || true)
dec_status_d=$(json_get "$dec_json_d" "status" 2>/dev/null || echo "none")
assert_eq "approved" "$dec_status_d" "policy controller approves adaptation for ai_adaptive arm"

# ---------------------------------------------------------------------------
# Test 6: Environment Isolation (No cross-contamination)
# ---------------------------------------------------------------------------
test_start "Isolation: Independent environments and clean global state"
# Verify run A has its own environment directory
s_dir_a=$(session_dir "$sess_a")
if [[ -d "${s_dir_a}/environment/Credentials" ]]; then has_env_a=0; else has_env_a=1; fi
assert_eq "0" "$has_env_a" "run A has isolated environment tree"

# Verify global runtime/environment was not modified
global_files=$(find "${MIRAGE_HOME}/runtime/environment" -type f 2>/dev/null | wc -l)
assert_eq "0" "$global_files" "global runtime/environment remains clean (0 files)"

# ---------------------------------------------------------------------------
# Test 7: Config Snapshot & Artifact Integrity
# ---------------------------------------------------------------------------
test_start "Artifacts: Snapshot and run record exist with valid JSON"
snapshot_file="${run_dir_a}/config_snapshot.json"
run_file="${run_dir_a}/run.json"

if [[ -f "$snapshot_file" && -f "$run_file" ]]; then artifacts_exist=0; else artifacts_exist=1; fi
assert_eq "0" "$artifacts_exist" "config_snapshot.json and run.json created"

snap_arm=$(json_get "$(cat "$snapshot_file")" "arm")
assert_eq "static_minimal" "$snap_arm" "config snapshot records accurate arm"

# ---------------------------------------------------------------------------
# Test 8: Risk Score Validation in Policy Controller (Point 1)
# ---------------------------------------------------------------------------
test_start "Controller: Rejects missing or malformed risk_score with explicit reason"
state_missing_risk='{"ts":"2026-10-17T10:00:10Z","session_id":"'$sess_c'","last_event_id":"evt-000002","context_dir":"Credentials","interest":{"credentials":50.0},"recent":{"credentials":1},"top":["credentials"]}'
dec_missing=$("${MIRAGE_HOME}/policy/controller.sh" "$sess_c" <<< "$state_missing_risk" || true)
dec_miss_status=$(json_get "$dec_missing" "status" 2>/dev/null || echo "none")
dec_miss_reason=$(json_get "$dec_missing" "reason" 2>/dev/null || echo "none")
assert_eq "rejected" "$dec_miss_status" "missing risk_score is rejected"
assert_eq "invalid_or_missing_risk_score" "$dec_miss_reason" "explicit reason for missing risk_score"

state_bad_risk='{"ts":"2026-10-17T10:00:10Z","session_id":"'$sess_c'","risk_score":"NaN","last_event_id":"evt-000002","context_dir":"Credentials","interest":{"credentials":50.0},"recent":{"credentials":1},"top":["credentials"]}'
dec_bad=$("${MIRAGE_HOME}/policy/controller.sh" "$sess_c" <<< "$state_bad_risk" || true)
dec_bad_status=$(json_get "$dec_bad" "status" 2>/dev/null || echo "none")
dec_bad_reason=$(json_get "$dec_bad" "reason" 2>/dev/null || echo "none")
assert_eq "rejected" "$dec_bad_status" "malformed risk_score string is rejected"
assert_eq "invalid_or_missing_risk_score" "$dec_bad_reason" "explicit reason for malformed risk_score"

# ---------------------------------------------------------------------------
# Test 9: Run Collision Protection (Point 2)
# ---------------------------------------------------------------------------
test_start "Run ID: Duplicate run initialization rejected"
if init_experiment_run "exp_arms" "static_minimal" "credential_hunter" 1001 1 >/dev/null 2>&1; then
    dup_succeeded=1
else
    dup_succeeded=0
fi
assert_eq "0" "$dup_succeeded" "duplicate run rejected on existing run_id"

test_summary
