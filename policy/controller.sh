#!/usr/bin/env bash
# policy/controller.sh — evaluates safety limits, controls adaptation and calls generator
# Usage: controller.sh <session_id> [state_json]
#        or: cat state.json | controller.sh <session_id>
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly SESSION_ID="${1:?Usage: controller.sh <session_id> [state_json]}"

if [[ $# -ge 2 && -n "$2" ]]; then
    state_json="$2"
else
    state_json=$(cat)
fi

if [[ -z "$state_json" ]] || ! json_valid "$state_json"; then
    log_error "controller: invalid state JSON"
    exit 1
fi

# Load safety limits from config
conf_file="${MIRAGE_CONFIG}/mirage.conf"
cooldown_limit=$(config_get "$conf_file" "cooldown" "10")
max_per_adapt=$(config_get "$conf_file" "max_decoys_per_adaptation" "6")
max_per_session=$(config_get "$conf_file" "max_decoys_per_session" "40")

# If session has dedicated environment, route all actions strictly into it
s_dir=$(session_dir "$SESSION_ID")
if [[ -d "${s_dir}/environment" ]]; then
    export MIRAGE_ENV_ROOT="${s_dir}/environment"
fi

# Check session arm (adaptation allowed only for adaptive arm)
settings_file=$(session_settings_file "$SESSION_ID")
session_arm="adaptive"
if [[ -f "$settings_file" ]]; then
    session_arm=$(json_get "$(cat "$settings_file")" "arm")
    [[ -z "$session_arm" ]] && session_arm="adaptive"
fi

# Extract state fields
current_ts=$(json_get "$state_json" "ts")
last_event_id=$(json_get "$state_json" "last_event_id")
risk_score=$(json_get "$state_json" "risk_score")

# Run evaluate to get satisfied rules
candidate_rules=$("${SCRIPT_DIR}/evaluate.sh" "$state_json")

# If no rules satisfied, nothing to adapt
num_rules=$(jq '. | length' <<< "$candidate_rules")
if (( num_rules == 0 )); then
    exit 0
fi

# Prioritise highest level: L3 > L2 > L1
best_rule=$(jq 'sort_by(.level) | reverse | .[0]' <<< "$candidate_rules")

level=$(json_get "$best_rule" "level")
category=$(json_get "$best_rule" "category")
count=$(json_get "$best_rule" "count")
mode=$(json_get "$best_rule" "mode")
trigger=$(json_get "$best_rule" "trigger")

# Generate unique decision and request IDs
rand_suffix=$(printf '%04x' $((RANDOM % 65536)))
decision_id="dec-$(date +%s 2>/dev/null || date +%s)-${rand_suffix}"
request_id="req-$(date +%s 2>/dev/null || date +%s)-${rand_suffix}"

# Safety Check 1: Arm check
decision_status="approved"
decision_reason="policy_threshold_met"

if [[ "$session_arm" != "adaptive" && "$session_arm" != "ai_adaptive" && "$session_arm" != "ai-adaptive" ]]; then
    decision_status="rejected"
    decision_reason="arm_is_${session_arm}_not_adaptive"
fi

# Safety Check 1b: Risk score validation (must be integer in [0, 100])
if [[ -z "$risk_score" ]] || ! [[ "$risk_score" =~ ^[0-9]+$ ]] || (( risk_score < 0 || risk_score > 100 )); then
    if [[ "$decision_status" == "approved" ]]; then
        decision_status="rejected"
        decision_reason="invalid_or_missing_risk_score"
    fi
fi

# Safety Check 2: Duplicate trigger check
decisions_log=$(session_decision_log "$SESSION_ID")
if [[ "$decision_status" == "approved" && -f "$decisions_log" ]]; then
    dup_count=$(grep -F "\"trigger\":\"${trigger}\"" "$decisions_log" | grep -c -F '"status":"approved"' || true)
    if (( dup_count > 0 )); then
        decision_status="suppressed"
        decision_reason="duplicate_trigger_already_executed"
    fi
fi

# Safety Check 3: Cooldown check (in event time)
if [[ "$decision_status" == "approved" && -f "$decisions_log" ]]; then
    last_approved_line=$(grep '"status":"approved"' "$decisions_log" | tail -n1 || true)
    if [[ -n "$last_approved_line" ]]; then
        last_adapt_ts=$(json_get "$last_approved_line" "event_ts")
        if [[ -n "$last_adapt_ts" && -n "$current_ts" ]]; then
            diff_sec=$(ts_diff "$last_adapt_ts" "$current_ts" 2>/dev/null || echo 999)
            if (( diff_sec < cooldown_limit && diff_sec >= 0 )); then
                decision_status="suppressed"
                decision_reason="cooldown_active_${diff_sec}s_lt_${cooldown_limit}s"
            fi
        fi
    fi
fi

# Safety Check 4: Decoy budget limits
current_decoys=$(session_decoy_count "$SESSION_ID")
if [[ "$decision_status" == "approved" ]]; then
    if (( current_decoys >= max_per_session )); then
        decision_status="rejected"
        decision_reason="session_decoy_budget_reached_${current_decoys}"
    elif (( current_decoys + count > max_per_session )); then
        # Trim count to fit remaining budget
        count=$(( max_per_session - current_decoys ))
    fi

    if (( count > max_per_adapt )); then
        count="$max_per_adapt"
    fi

    if (( count <= 0 )); then
        decision_status="rejected"
        decision_reason="zero_decoys_permitted"
    fi
fi

# ---------------------------------------------------------------------------
# AI Advisor Consultation (for ai_adaptive arm)
# The AI advisor suggests category, confidence, and reasoning.
# The policy controller and safety validator retain final authority.
# ---------------------------------------------------------------------------
ai_advisor_status="disabled"
fallback_used="false"
effective_strategy="rule_based"
ai_failure_reason="null"
ai_recommendation_json="null"

if [[ "$session_arm" == "ai_adaptive" || "$session_arm" == "ai-adaptive" ]]; then
    if [[ "$decision_status" == "approved" ]]; then
        ai_out=""
        ai_exit=0
        if command -v timeout >/dev/null 2>&1; then
            ai_out=$(timeout 3 "${MIRAGE_HOME}/intelligence/ai_advisor.sh" "$SESSION_ID" "$state_json" 2>/dev/null) || ai_exit=$?
        else
            ai_out=$("${MIRAGE_HOME}/intelligence/ai_advisor.sh" "$SESSION_ID" "$state_json" 2>/dev/null) || ai_exit=$?
        fi

        if (( ai_exit == 124 )); then
            ai_advisor_status="failed"
            fallback_used="true"
            effective_strategy="rule_based_fallback"
            ai_failure_reason="timeout"
            log_warn "controller: AI advisor timed out; falling back to rule-based category (${category})"
        elif (( ai_exit != 0 )) || [[ -z "$ai_out" ]]; then
            ai_advisor_status="failed"
            fallback_used="true"
            effective_strategy="rule_based_fallback"
            ai_failure_reason="service_error_code_${ai_exit}"
            log_warn "controller: AI advisor failed (code ${ai_exit}); falling back to rule-based category (${category})"
        elif ! json_valid "$ai_out"; then
            ai_advisor_status="failed"
            fallback_used="true"
            effective_strategy="rule_based_fallback"
            ai_failure_reason="invalid_json"
            log_warn "controller: AI advisor returned malformed JSON; falling back to rule-based category (${category})"
        else
            ai_rec_cat=$(json_get "$ai_out" "category")
            case "$ai_rec_cat" in
                credentials|database|system|cloud|network|sensitive_data|recon)
                    ai_advisor_status="success"
                    fallback_used="false"
                    effective_strategy="ai_recommended"
                    ai_failure_reason="null"
                    ai_recommendation_json="$ai_out"
                    category="$ai_rec_cat"
                    log_info "controller: AI advisor recommended category: ${category} (confidence: $(json_get "$ai_out" "confidence"))"
                    ;;
                *)
                    ai_advisor_status="failed"
                    fallback_used="true"
                    effective_strategy="rule_based_fallback"
                    ai_failure_reason="unsupported_category_${ai_rec_cat}"
                    ai_recommendation_json="$ai_out"
                    log_warn "controller: AI advisor suggested unsupported category '${ai_rec_cat}'; falling back to rule-based category (${category})"
                    ;;
            esac
        fi
    else
        ai_advisor_status="skipped_decision_not_approved"
        effective_strategy="none"
    fi
fi

# Resolve destination directory through placement.sh for the target category (never use attacker cwd)
destination=$("${MIRAGE_HOME}/deception/placement.sh" "$category" 2>/dev/null || echo "$category")

# Execute generator if approved
generator_result='{"status":"none"}'
if [[ "$decision_status" == "approved" ]]; then
    # Build request JSON
    request_json=$(jq -n \
        --arg req_id "$request_id" \
        --arg sess_id "$SESSION_ID" \
        --arg cat "$category" \
        --arg dest "$destination" \
        --argjson cnt "$count" \
        --arg mde "$mode" \
        --arg ev_ts "$current_ts" \
        --arg lvl "$level" \
        --arg trig "$trigger" \
        '{
            request_id: $req_id,
            session_id: $sess_id,
            level: $lvl,
            category: $cat,
            destination: $dest,
            count: $cnt,
            mode: $mde,
            event_ts: $ev_ts,
            trigger: $trig
        }')

    # Call deception generator
    generator_result=$("${MIRAGE_HOME}/deception/generator.sh" <<< "$request_json" 2>/dev/null || echo '{"status":"error"}')
fi

# State summary for audit trail
risk_num_json="null"
if [[ -n "$risk_score" && "$risk_score" =~ ^[0-9]+$ ]]; then
    risk_num_json="$risk_score"
fi

state_summary=$(jq -c -n \
    --argjson risk "$risk_num_json" \
    --arg cat "$category" \
    --arg lvl "$level" \
    '{risk: $risk, top_category: $cat, level: $lvl}')

# Build final decision JSON
decision_json=$(jq -c -n \
    --arg dec_id "$decision_id" \
    --arg req_id "$request_id" \
    --arg trig "$trigger" \
    --arg lvl "$level" \
    --arg cat "$category" \
    --arg dest "$destination" \
    --argjson cnt "$count" \
    --arg stat "$decision_status" \
    --arg reas "$decision_reason" \
    --arg ev_id "$last_event_id" \
    --arg ev_ts "$current_ts" \
    --argjson state_sum "$state_summary" \
    --argjson res "$generator_result" \
    --arg ai_stat "$ai_advisor_status" \
    --argjson ai_fallback "$fallback_used" \
    --arg ai_strat "$effective_strategy" \
    --arg ai_reas "$ai_failure_reason" \
    --argjson ai_rec "$ai_recommendation_json" \
    '{
        decision_id: $dec_id,
        request_id: $req_id,
        trigger: $trig,
        level: $lvl,
        category: $cat,
        destination: $dest,
        count: $cnt,
        status: $stat,
        reason: $reas,
        event_id: $ev_id,
        event_ts: $ev_ts,
        state_summary: $state_sum,
        ai_advisor: {
            status: $ai_stat,
            fallback_used: $ai_fallback,
            effective_strategy: $ai_strat,
            failure_reason: (if $ai_reas == "null" then null else $ai_reas end),
            recommendation: $ai_rec
        },
        result: $res
    }')

# Append decision to session's decisions.jsonl
mkdir -p "$(dirname "$decisions_log")"
echo "$decision_json" >> "$decisions_log"

# Output decision JSON line
echo "$decision_json"
