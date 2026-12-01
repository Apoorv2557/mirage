#!/usr/bin/env bash
# tests/integration/test_loop.sh — tests the complete closed loop end-to-end
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_loop.sh (End-to-End Loop & Determinism) ==="

sample_file="${MIRAGE_HOME}/examples/demo_session.jsonl"
sess_a="s-test-loop-run1"
sess_b="s-test-loop-run2"

test_start "Run replay on demo_session.jsonl (Run 1)"
out1=$("${MIRAGE_HOME}/bin/mirage" replay "$sample_file" "$sess_a" adaptive)
assert_ne "" "$out1" "replay run 1 produced state output"

test_start "Run replay on demo_session.jsonl (Run 2)"
out2=$("${MIRAGE_HOME}/bin/mirage" replay "$sample_file" "$sess_b" adaptive)
assert_ne "" "$out2" "replay run 2 produced state output"

test_start "Verify determinism (Risk score identical between runs)"
risk1=$(json_get "$out1" "risk_score")
risk2=$(json_get "$out2" "risk_score")
assert_eq "$risk1" "$risk2" "risk scores match ($risk1 == $risk2)"

test_start "Verify determinism (Top categories match between runs)"
top1=$(jq -c '.top' <<< "$out1")
top2=$(jq -c '.top' <<< "$out2")
assert_eq "$top1" "$top2" "top categories match ($top1 == $top2)"

test_start "Verify adaptations occurred (decisions.jsonl exists and has approvals)"
dec_log=$(session_decision_log "$sess_a")
approvals=$(grep -c '"status":"approved"' "$dec_log" || echo 0)
if (( approvals > 0 )); then has_app=0; else has_app=1; fi
assert_eq "0" "$has_app" "adaptations were approved"

test_start "Verify new decoys were created on disk"
d_count=$(session_decoy_count "$sess_a")
# Started with 12 seed decoys, adaptations added more
if (( d_count > 12 )); then added=0; else added=1; fi
assert_eq "0" "$added" "decoys increased beyond baseline ($d_count > 12)"

test_summary
