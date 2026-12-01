#!/usr/bin/env bash
# intelligence/profile.sh — end-of-session attacker profile & behavior heuristic
# Usage: profile.sh <session_id>
#
# Notes:
# - Infers primary apparent interest from state.json and config/profiles.conf.
# - Classifies session as "likely automated" or "likely interactive" using a
#   simple timing & command-repetition heuristic (not definitive attribution).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly SESSION_ID="${1:?Usage: profile.sh <session_id>}"

state_file=$(session_state_file "$SESSION_ID")
event_log=$(session_event_log "$SESSION_ID")
if [[ ! -f "$state_file" ]]; then
    if [[ -f "$event_log" ]]; then
        "${SCRIPT_DIR}/engine.sh" "$SESSION_ID" > "$state_file"
    else
        log_error "No events or state found for session $SESSION_ID"
        exit 1
    fi
fi

state_json=$(cat "$state_file")

# Extract top category
top_category=$(jq -r '.top[0] // "recon"' <<< "$state_json")

# Look up profile label and description from config/profiles.conf
profiles_conf="${MIRAGE_CONFIG}/profiles.conf"
profile_label="Reconnaissance"
profile_desc="Attacker performed general exploration."

if [[ -f "$profiles_conf" ]]; then
    match=$(config_table_lookup "$profiles_conf" 1 "$top_category" | head -n1 || true)
    if [[ -n "$match" ]]; then
        profile_label=$(echo "$match" | awk -F ' :: ' '{print $2}')
        profile_desc=$(echo "$match" | awk -F ' :: ' '{print $3}')
    fi
fi

# Count decoys touched from event log
decoys_accessed=0
if [[ -f "$event_log" ]]; then
    decoys_accessed=$(grep -c '"decoy_id"' "$event_log" 2>/dev/null || true)
    [[ "$decoys_accessed" =~ ^[0-9]+$ ]] || decoys_accessed=0
fi

# Human-vs-automation heuristic (timing intervals + command repetition)
AWK_CMD="awk"
if command -v gawk >/dev/null 2>&1; then
    AWK_CMD="gawk"
fi

behavior_hint_json='{"classification":"likely interactive","confidence":"low","is_heuristic":true,"heuristic_note":"Timing and command-repetition heuristic; insufficient event timing samples.","metrics_used":{"timed_intervals":0,"min_interval_sec":0,"median_interval_sec":0,"mean_interval_sec":0,"fast_interval_ratio":0,"total_commands":0,"unique_commands":0,"repetition_ratio":0}}'

if [[ -f "$event_log" ]]; then
    behavior_hint_json=$("$AWK_CMD" -f "${SCRIPT_DIR}/behavior_hint.awk" "$event_log" 2>/dev/null || echo "$behavior_hint_json")
fi

# Build profile JSON
jq -n \
    --arg session_id "$SESSION_ID" \
    --arg top_category "$top_category" \
    --arg profile_label "$profile_label" \
    --arg profile_desc "$profile_desc" \
    --argjson decoys_accessed "$decoys_accessed" \
    --argjson state "$state_json" \
    --argjson behavior_hint "$behavior_hint_json" \
    '{
        session_id: $session_id,
        attacker_type: $profile_label,
        description: $profile_desc,
        primary_interest: $top_category,
        risk_score: $state.risk_score,
        risk_level: $state.risk_level,
        stages_observed: $state.stages,
        final_stage: $state.stage,
        total_events: $state.event_count,
        decoys_interacted: $decoys_accessed,
        interests: $state.interest,
        behavior_hint: $behavior_hint,
        mitre_techniques: ($state.mitre_techniques // []),
        mitre_note: ($state.mitre_note // "approximate mapping for triage, not attribution")
    }'
