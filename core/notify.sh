#!/usr/bin/env bash
# core/notify.sh — Alert evaluator and notification sink for MIRAGE
# Usage: notify.sh <session_id> <event_json> [state_json]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly SESSION_ID="${1:?Usage: notify.sh <session_id> <event_json> [state_json]}"
readonly EVENT_JSON="${2:?event_json required}"
STATE_JSON="${3:-}"
[[ -z "$STATE_JSON" ]] && STATE_JSON='{}'
readonly STATE_JSON

alerts_conf="${MIRAGE_CONFIG}/alerts.conf"
alerts_enabled=$(config_get "$alerts_conf" "alerts_enabled" "true")
if [[ "$alerts_enabled" != "true" && "$alerts_enabled" != "yes" && "$alerts_enabled" != "1" ]]; then
    exit 0
fi

log_cfg=$(config_get "$alerts_conf" "alert_log_file" "runtime/alerts.log")
if [[ "$log_cfg" == runtime/* ]]; then
    alert_log="${MIRAGE_RUNTIME}/${log_cfg#runtime/}"
elif [[ "$log_cfg" == /* ]]; then
    alert_log="$log_cfg"
else
    alert_log="${MIRAGE_HOME}/${log_cfg}"
fi

risk_threshold=$(config_get "$alerts_conf" "risk_threshold" "80" || true)
rate_limit_sec=$(config_get "$alerts_conf" "rate_limit_seconds" "5" || true)
webhook_enabled=$(config_get "$alerts_conf" "webhook_enabled" "false" || true)
webhook_url=$(config_get "$alerts_conf" "webhook_url" "" || true)
webhook_timeout=$(config_get "$alerts_conf" "webhook_timeout_seconds" "3" || true)

s_dir=$(session_dir "$SESSION_ID")
mkdir -p "$s_dir" "$(dirname "$alert_log")"
alerted_file="${s_dir}/.alerted_triggers"
last_alert_file="${s_dir}/.last_alert_epoch"
touch "$alerted_file"

already_alerted() {
    local trig="$1"
    grep -qxF "$trig" "$alerted_file" 2>/dev/null
}

rate_limited() {
    local now_epoch="$1"
    if (( rate_limit_sec <= 0 )) || [[ ! -f "$last_alert_file" ]]; then
        return 1
    fi
    local prev_epoch
    prev_epoch=$(cat "$last_alert_file" 2>/dev/null || echo 0)
    if [[ "$prev_epoch" =~ ^[0-9]+$ ]] && (( now_epoch - prev_epoch < rate_limit_sec )); then
        return 0
    fi
    return 1
}

emit_alert() {
    local trigger="$1"
    local severity="$2"
    local message="$3"
    local event_ts="$4"
    local risk_val="$5"
    local resource="$6"

    if already_alerted "$trigger"; then
        return 0
    fi

    local now_epoch
    now_epoch=$(date -u +%s 2>/dev/null || date +%s)
    if rate_limited "$now_epoch"; then
        return 0
    fi

    local payload
    payload=$(jq -c -n \
        --arg ts "$event_ts" \
        --arg sid "$SESSION_ID" \
        --arg trig "$trigger" \
        --arg sev "$severity" \
        --arg msg "$message" \
        --arg res "$resource" \
        --argjson risk "$risk_val" \
        '{
            timestamp: $ts,
            session_id: $sid,
            trigger: $trig,
            severity: $sev,
            risk_score: $risk,
            resource: (if ($res | length) > 0 then $res else null end),
            message: $msg
        }')

    printf '%s\n' "$payload" >> "$alert_log"
    printf '%s\n' "$trigger" >> "$alerted_file"
    printf '%s\n' "$now_epoch" > "$last_alert_file"

    if [[ "$webhook_enabled" == "true" && ( "$webhook_url" == http://* || "$webhook_url" == https://* ) ]]; then
        if command -v curl >/dev/null 2>&1; then
            curl -fsS -m "$webhook_timeout" -X POST -H "Content-Type: application/json" -d "$payload" "$webhook_url" >/dev/null 2>&1 || true
        fi
    fi
}

ev_type=$(json_get "$EVENT_JSON" "event_type")
ev_ts=$(json_get "$EVENT_JSON" "timestamp")
[[ -z "$ev_ts" ]] && ev_ts=$(now_utc)
decoy_id=$(json_get "$EVENT_JSON" "decoy_id")
canary_id=$(json_get "$EVENT_JSON" "canary_id")
resource=$(json_get "$EVENT_JSON" "resource")
risk_score=$(jq -r '.risk_score // 0' <<< "$STATE_JSON" 2>/dev/null || echo 0)
[[ "$risk_score" =~ ^[0-9]+$ ]] || risk_score=0

# 1. Trigger: canary_seen (never include raw canary token/secret in message)
if [[ "$ev_type" == "canary_seen" || -n "$canary_id" ]]; then
    msg="Canary tripwire triggered in session ${SESSION_ID}"
    if [[ -n "$resource" ]]; then
        msg="${msg} on ${resource}"
    fi
    emit_alert "canary_seen" "critical" "$msg" "$ev_ts" "$risk_score" "$resource"
fi

# 2. Trigger: first touch of any decoy
if [[ -n "$decoy_id" ]]; then
    msg="First decoy interaction detected in session ${SESSION_ID} (${decoy_id})"
    if [[ -n "$resource" ]]; then
        msg="${msg} at ${resource}"
    fi
    emit_alert "first_decoy_touch" "high" "$msg" "$ev_ts" "$risk_score" "$resource"
fi

# 3. Trigger: risk crossing configured threshold
if (( risk_score >= risk_threshold )); then
    msg="Session ${SESSION_ID} risk score crossed threshold (${risk_score} >= ${risk_threshold})"
    emit_alert "risk_threshold" "high" "$msg" "$ev_ts" "$risk_score" "$resource"
fi

exit 0
