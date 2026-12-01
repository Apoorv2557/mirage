#!/usr/bin/env bash
# intelligence/ai_advisor.sh — AI advisor for adaptive deception recommendation
# Usage: ai_advisor.sh <session_id> [state_json] [--simulate <failure_mode>]
# Output: JSON object with recommended category, confidence, mode, and reasoning
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly SESSION_ID="${1:?Usage: ai_advisor.sh <session_id> [state_json]}"
shift || true

state_json=""
sim_mode="${MIRAGE_AI_SIMULATE_FAILURE:-}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --simulate)
            sim_mode="$2"
            shift 2
            ;;
        *)
            if [[ -z "$state_json" ]]; then
                state_json="$1"
            fi
            shift
            ;;
    esac
done

if [[ -z "$state_json" ]]; then
    if ! [ -t 0 ]; then
        state_json=$(cat)
    fi
fi

# ---------------------------------------------------------------------------
# 1. Failure Simulation Modes (for deterministic testing & fallback validation)
# ---------------------------------------------------------------------------
if [[ -n "$sim_mode" ]]; then
    case "$sim_mode" in
        timeout)
            log_warn "ai_advisor: simulating service timeout"
            # Simulate timeout by exiting with code 124 (standard coreutils timeout exit code)
            exit 124
            ;;
        invalid_json)
            echo "{ 'status': 'success', 'category': credentials, malformed ... "
            exit 0
            ;;
        unavailable)
            log_error "ai_advisor: simulated AI service unavailable"
            exit 2
            ;;
        invalid_category)
            jq -c -n '{
                status: "success",
                category: "unsupported_alien_category_xyz",
                confidence: 0.99,
                mode: "pattern_prediction",
                reasoning: "Invalid category injected for fallback testing."
            }'
            exit 0
            ;;
    esac
fi

# Validate input state
if [[ -z "$state_json" ]] || ! json_valid "$state_json"; then
    log_error "ai_advisor: missing or invalid state JSON"
    exit 1
fi

# ---------------------------------------------------------------------------
# 2. Extract Attacker Telemetry from State
# ---------------------------------------------------------------------------
top_cat=$(jq -r '.top[0] // empty' <<< "$state_json")
last_cat=$(json_get "$state_json" "last_category")
risk_score=$(jq -r '.risk_score // 0' <<< "$state_json")
event_count=$(jq -r '.event_count // 0' <<< "$state_json")
interest_obj=$(jq -c '.interest // {}' <<< "$state_json")

# Determine primary focus
rec_category="$top_cat"
if [[ -z "$rec_category" || "$rec_category" == "recon" ]]; then
    rec_category="$last_cat"
fi
if [[ -z "$rec_category" || "$rec_category" == "recon" ]]; then
    rec_category="credentials"
fi

# Calculate confidence based on interest concentration and risk
conf_val="0.75"
if (( risk_score >= 50 )); then
    conf_val="0.85"
fi
if (( risk_score >= 80 )); then
    conf_val="0.95"
fi

# Synthesize advisory reasoning
reasoning="Attacker telemetry indicates ${rec_category} targeting (risk_score=${risk_score}, events=${event_count}). Suggesting proactive ${rec_category} decoy placement."

# ---------------------------------------------------------------------------
# 3. External Endpoint Integration (if configured)
# ---------------------------------------------------------------------------
if [[ -n "${MIRAGE_AI_ENDPOINT:-}" ]]; then
    ai_resp=""
    if ai_resp=$(curl -s --max-time 3 "${MIRAGE_AI_ENDPOINT}" \
        -H "Content-Type: application/json" \
        -d "$state_json" 2>/dev/null); then
        if json_valid "$ai_resp"; then
            echo "$ai_resp"
            exit 0
        else
            log_warn "ai_advisor: external endpoint returned invalid JSON; falling back to internal heuristics"
        fi
    else
        log_warn "ai_advisor: external endpoint unreachable; falling back to internal heuristics"
    fi
fi

# ---------------------------------------------------------------------------
# 4. Emit Valid Advisory Output
# ---------------------------------------------------------------------------
jq -c -n \
    --arg sid "$SESSION_ID" \
    --arg cat "$rec_category" \
    --argjson conf "$conf_val" \
    --arg mode "pattern_prediction" \
    --arg reason "$reasoning" \
    --argjson interest "$interest_obj" \
    '{
        session_id: $sid,
        status: "success",
        category: $cat,
        confidence: $conf,
        mode: $mode,
        reasoning: $reason,
        supporting_evidence: {
            top_interest: $interest,
            confidence_level: (if $conf >= 0.85 then "high" else "moderate" end)
        }
    }'
