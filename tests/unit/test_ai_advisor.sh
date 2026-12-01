#!/usr/bin/env bash
# tests/unit/test_ai_advisor.sh — unit tests for AI advisor and explicit fallback handling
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

echo "=== Running test_ai_advisor.sh (AI Advisor & Fallback Contract) ==="

"${MIRAGE_HOME}/scripts/clean.sh" --force >/dev/null

mock_state='{
    "session_id": "s-test-ai-01",
    "event_count": 8,
    "last_event_id": "evt-000008",
    "last_event_type": "command_exec",
    "last_category": "credentials",
    "ts": "2026-10-17T10:00:40Z",
    "risk_score": 75,
    "risk_level": "medium",
    "stage": "credential_access",
    "stages": ["recon", "credential_access"],
    "interest": {"credentials": 60.0, "recon": 20.0},
    "recent": {"credentials": 3},
    "top": ["credentials", "recon"],
    "context_dir": "Credentials"
}'

# ---------------------------------------------------------------------------
# Test 1: AI Advisor Standalone Advisory Contract
# ---------------------------------------------------------------------------
test_start "AI Advisor: Generates valid structured recommendation"
ai_out=$("${MIRAGE_HOME}/intelligence/ai_advisor.sh" "s-test-ai-01" "$mock_state")
assert_true "json_valid '$ai_out'" "advisor returns valid JSON"

ai_stat=$(json_get "$ai_out" "status")
ai_cat=$(json_get "$ai_out" "category")
ai_conf=$(json_get "$ai_out" "confidence")
ai_mode=$(json_get "$ai_out" "mode")

assert_eq "success" "$ai_stat" "advisor status is success"
assert_eq "credentials" "$ai_cat" "advisor recommends primary category"
assert_eq "pattern_prediction" "$ai_mode" "advisor specifies recommendation mode"
assert_true "(( $(awk 'BEGIN{print ('"$ai_conf"' >= 0.70)}') ))" "advisor confidence is >= 0.70"

# ---------------------------------------------------------------------------
# Test 2: AI Advisor Simulation Failure Modes
# ---------------------------------------------------------------------------
test_start "AI Advisor Simulation: Timeout, invalid JSON, and unavailable"
# 1. Timeout simulation (exit code 124)
timeout_status=0
"${MIRAGE_HOME}/intelligence/ai_advisor.sh" "s-test-ai-01" "$mock_state" --simulate timeout >/dev/null 2>&1 || timeout_status=$?
assert_eq "124" "$timeout_status" "simulated timeout exits with code 124"

# 2. Invalid JSON simulation
bad_json_out=$("${MIRAGE_HOME}/intelligence/ai_advisor.sh" "s-test-ai-01" "$mock_state" --simulate invalid_json 2>/dev/null || true)
assert_false "json_valid '$bad_json_out'" "simulated invalid JSON produces malformed output"

# 3. Unavailable simulation (exit code 2)
unavail_status=0
"${MIRAGE_HOME}/intelligence/ai_advisor.sh" "s-test-ai-01" "$mock_state" --simulate unavailable >/dev/null 2>&1 || unavail_status=$?
assert_eq "2" "$unavail_status" "simulated service unavailable exits with code 2"

# ---------------------------------------------------------------------------
# Test 3: Policy Controller Integration — Successful AI-Assisted Recommendation
# ---------------------------------------------------------------------------
test_start "Policy Controller: ai_adaptive arm uses AI recommendation when healthy"
s_ai="s-test-ai-healthy"
"${MIRAGE_HOME}/core/session.sh" new "ai_adaptive" "$s_ai" >/dev/null
s_ai_dir=$(session_dir "$s_ai")
export MIRAGE_ENV_ROOT="${s_ai_dir}/environment"

dec_json=$("${MIRAGE_HOME}/policy/controller.sh" "$s_ai" <<< "$mock_state")
dec_stat=$(json_get "$dec_json" "status")
ai_advisor_stat=$(jq -r '.ai_advisor.status' <<< "$dec_json")
fallback_used=$(jq '.ai_advisor.fallback_used' <<< "$dec_json")
strategy=$(jq -r '.ai_advisor.effective_strategy' <<< "$dec_json")

assert_eq "approved" "$dec_stat" "decision approved under ai_adaptive"
assert_eq "success" "$ai_advisor_stat" "ai_advisor status is success"
assert_eq "false" "$fallback_used" "fallback was NOT used"
assert_eq "ai_recommended" "$strategy" "effective strategy is ai_recommended"

"${MIRAGE_HOME}/core/session.sh" end "$s_ai" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Test 4: Policy Controller Fallback — Injected Timeout
# ---------------------------------------------------------------------------
test_start "Policy Controller: Fallback to rule-based on AI advisor timeout"
s_to="s-test-ai-timeout"
"${MIRAGE_HOME}/core/session.sh" new "ai_adaptive" "$s_to" >/dev/null
s_to_dir=$(session_dir "$s_to")
export MIRAGE_ENV_ROOT="${s_to_dir}/environment"

export MIRAGE_AI_SIMULATE_FAILURE="timeout"
dec_to_json=$("${MIRAGE_HOME}/policy/controller.sh" "$s_to" <<< "$mock_state")
unset MIRAGE_AI_SIMULATE_FAILURE

to_dec_stat=$(json_get "$dec_to_json" "status")
to_ai_stat=$(jq -r '.ai_advisor.status' <<< "$dec_to_json")
to_fallback=$(jq '.ai_advisor.fallback_used' <<< "$dec_to_json")
to_strategy=$(jq -r '.ai_advisor.effective_strategy' <<< "$dec_to_json")
to_reason=$(jq -r '.ai_advisor.failure_reason' <<< "$dec_to_json")

assert_eq "approved" "$to_dec_stat" "adaptation still succeeds via fallback"
assert_eq "failed" "$to_ai_stat" "ai_advisor status is failed"
assert_eq "true" "$to_fallback" "fallback_used is true"
assert_eq "rule_based_fallback" "$to_strategy" "effective strategy is rule_based_fallback"
assert_eq "timeout" "$to_reason" "failure reason recorded as timeout"

"${MIRAGE_HOME}/core/session.sh" end "$s_to" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Test 5: Policy Controller Fallback — Injected Invalid JSON
# ---------------------------------------------------------------------------
test_start "Policy Controller: Fallback to rule-based on AI advisor invalid JSON"
s_inv="s-test-ai-invalid-json"
"${MIRAGE_HOME}/core/session.sh" new "ai_adaptive" "$s_inv" >/dev/null
s_inv_dir=$(session_dir "$s_inv")
export MIRAGE_ENV_ROOT="${s_inv_dir}/environment"

export MIRAGE_AI_SIMULATE_FAILURE="invalid_json"
dec_inv_json=$("${MIRAGE_HOME}/policy/controller.sh" "$s_inv" <<< "$mock_state")
unset MIRAGE_AI_SIMULATE_FAILURE

inv_fallback=$(jq '.ai_advisor.fallback_used' <<< "$dec_inv_json")
inv_strategy=$(jq -r '.ai_advisor.effective_strategy' <<< "$dec_inv_json")
inv_reason=$(jq -r '.ai_advisor.failure_reason' <<< "$dec_inv_json")

assert_eq "true" "$inv_fallback" "fallback_used is true on invalid JSON"
assert_eq "rule_based_fallback" "$inv_strategy" "effective strategy is rule_based_fallback"
assert_eq "invalid_json" "$inv_reason" "failure reason recorded as invalid_json"

"${MIRAGE_HOME}/core/session.sh" end "$s_inv" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Test 6: Policy Controller Fallback — Unsupported Category Rejected
# ---------------------------------------------------------------------------
test_start "Policy Controller: Unsupported AI category rejected and fallen back"
s_cat="s-test-ai-invalid-cat"
"${MIRAGE_HOME}/core/session.sh" new "ai_adaptive" "$s_cat" >/dev/null
s_cat_dir=$(session_dir "$s_cat")
export MIRAGE_ENV_ROOT="${s_cat_dir}/environment"

export MIRAGE_AI_SIMULATE_FAILURE="invalid_category"
dec_cat_json=$("${MIRAGE_HOME}/policy/controller.sh" "$s_cat" <<< "$mock_state")
unset MIRAGE_AI_SIMULATE_FAILURE

cat_fallback=$(jq '.ai_advisor.fallback_used' <<< "$dec_cat_json")
cat_strategy=$(jq -r '.ai_advisor.effective_strategy' <<< "$dec_cat_json")
cat_reason=$(jq -r '.ai_advisor.failure_reason' <<< "$dec_cat_json")

assert_eq "true" "$cat_fallback" "fallback_used is true on unsupported category"
assert_eq "rule_based_fallback" "$cat_strategy" "effective strategy is rule_based_fallback"
assert_true "[[ '$cat_reason' == *'unsupported_category'* ]]" "reason identifies unsupported category"

"${MIRAGE_HOME}/core/session.sh" end "$s_cat" >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Test 7: Metrics Engine Distinguishes AI Success vs Fallback
# ---------------------------------------------------------------------------
test_start "Metrics Engine: Distinct classification of successful AI vs fallback runs"
# 1. Evaluate metrics on healthy AI session
m_healthy=$("${MIRAGE_HOME}/experiments/metrics/calculator.sh" "$s_ai")
h_ai_stat=$(jq -r '.summary_metrics.ai_advisor_status' <<< "$m_healthy")
h_ai_fall=$(jq '.summary_metrics.fallback_used' <<< "$m_healthy")
h_ai_strat=$(jq -r '.summary_metrics.effective_strategy' <<< "$m_healthy")

assert_eq "success" "$h_ai_stat" "healthy run reports ai_advisor_status=success"
assert_eq "false" "$h_ai_fall" "healthy run reports fallback_used=false"
assert_eq "ai_recommended" "$h_ai_strat" "healthy run reports effective_strategy=ai_recommended"

# 2. Evaluate metrics on timeout session
m_to=$("${MIRAGE_HOME}/experiments/metrics/calculator.sh" "$s_to")
to_ai_stat_m=$(jq -r '.summary_metrics.ai_advisor_status' <<< "$m_to")
to_ai_fall_m=$(jq '.summary_metrics.fallback_used' <<< "$m_to")
to_ai_strat_m=$(jq -r '.summary_metrics.effective_strategy' <<< "$m_to")

assert_eq "fallback" "$to_ai_stat_m" "fallback run reports ai_advisor_status=fallback"
assert_eq "true" "$to_ai_fall_m" "fallback run reports fallback_used=true"
assert_eq "rule_based_fallback" "$to_ai_strat_m" "fallback run reports effective_strategy=rule_based_fallback"

echo "All AI advisor and fallback tests passed!"
exit 0
