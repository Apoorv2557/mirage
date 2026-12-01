#!/usr/bin/env bash
# core/iocs.sh — Export Indicators of Compromise (IOCs) for a MIRAGE session
# Usage: iocs.sh <session_id> [--format json|csv]
# Security: Never includes plaintext passwords or sensitive hashes.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

SESSION_ID=""
FORMAT="json"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --format)
            FORMAT="${2:?format required}"
            shift 2
            ;;
        -h|--help)
            echo "Usage: mirage iocs <session_id> [--format json|csv]"
            exit 0
            ;;
        *)
            if [[ -z "$SESSION_ID" ]]; then
                SESSION_ID="$1"
                shift
            else
                log_error "Unknown argument: $1"
                exit 1
            fi
            ;;
    esac
done

if [[ -z "$SESSION_ID" ]]; then
    log_error "Usage: mirage iocs <session_id> [--format json|csv]"
    exit 1
fi

if [[ "$FORMAT" != "json" && "$FORMAT" != "csv" ]]; then
    log_error "Invalid format '$FORMAT' (allowed: json, csv)"
    exit 1
fi

s_dir=$(session_dir "$SESSION_ID")
if [[ ! -d "$s_dir" ]]; then
    log_error "Session not found: $SESSION_ID"
    exit 1
fi

ev_log=$(session_event_log "$SESSION_ID")
settings_f=$(session_settings_file "$SESSION_ID")
session_f="${s_dir}/session.json"
registry_f=$(session_decoy_registry "$SESSION_ID")

events_array="[]"
if [[ -f "$ev_log" && -s "$ev_log" ]]; then
    events_array=$(jq -s '.' "$ev_log")
fi

settings_obj="{}"
if [[ -f "$settings_f" ]]; then
    settings_obj=$(cat "$settings_f")
fi

session_obj="{}"
if [[ -f "$session_f" ]]; then
    session_obj=$(cat "$session_f")
fi

decoys_paths_json="[]"
if [[ -f "$registry_f" && -s "$registry_f" ]]; then
    decoys_paths_json=$(awk -F '\t' 'NF >= 4 { print $4 }' "$registry_f" | jq -R . | jq -s 'unique')
fi

ioc_json=$(jq -n \
    --arg sid "$SESSION_ID" \
    --arg gen_ts "$(now_utc)" \
    --argjson events "$events_array" \
    --argjson settings "$settings_obj" \
    --argjson sess "$session_obj" \
    --argjson reg_paths "$decoys_paths_json" \
    '{
        session_id: $sid,
        generated_at: $gen_ts,
        note: "Extracted session indicators for defender triage; plaintext passwords excluded.",
        source_ips: (
            (
                [$settings.remote_ip, $sess.remote_ip]
                + [ $events[] | (.detail.remote_ip // .detail.metadata.client_ip // .remote_address // empty) ]
            )
            | map(select(type == "string" and length > 0))
            | unique
        ),
        usernames_tried: (
            (
                [$settings.user, $sess.user]
                + [ $events[] | (.user // .detail.metadata.username // empty) ]
            )
            | map(select(type == "string" and length > 0 and . != "authenticating..."))
            | unique
        ),
        canary_tokens_touched: (
            [ $events[] | select(.event_type == "canary_seen" or (.canary_id // "") != "") | .canary_id ]
            | map(select(type == "string" and length > 0))
            | unique
        ),
        commands_run: (
            [ $events[] | .command // empty ]
            | map(select(type == "string" and length > 0))
            | unique
        ),
        decoy_paths_touched: (
            [
                $events[]
                | select(
                    ((.decoy_id // "") != "")
                    or (.event_type == "canary_seen")
                    or ((.resource // "") as $r | ($r != "" and ($reg_paths | index($r) != null)))
                )
                | .resource
            ]
            | map(select(type == "string" and length > 0))
            | unique
        )
    }')

if [[ "$FORMAT" == "json" ]]; then
    echo "$ioc_json"
else
    echo "type,value,session_id"
    jq -r --arg sid "$SESSION_ID" '
        def emit(t; arr): arr[] | [t, ., $sid] | @csv;
        emit("source_ip"; .source_ips),
        emit("username_tried"; .usernames_tried),
        emit("canary_token"; .canary_tokens_touched),
        emit("command"; .commands_run),
        emit("decoy_path"; .decoy_paths_touched)
    ' <<< "$ioc_json"
fi
