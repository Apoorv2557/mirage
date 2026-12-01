#!/usr/bin/env bash
# events/normalize.sh — normalise one raw event into the MIRAGE event schema
# Usage: echo '{"raw":"event"}' | normalize.sh <session_id> <seq>
# Exit codes: 0=success, 3=rejected (bad input), 4=ignored (mirage's own write)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "$SCRIPT_DIR/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly SESSION_ID="${1:?Usage: normalize.sh <session_id> <seq>}"
readonly SEQ="${2:?Usage: normalize.sh <session_id> <seq>}"

# Read raw event from stdin
raw_event=$(cat)

# Validate it is JSON
if [[ -z "$raw_event" ]] || ! json_valid "$raw_event"; then
    log_error "normalize: invalid JSON input"
    exit 3
fi

# Check for MIRAGE's own writes (ignore decoy creation to avoid self-counting)
raw_source=$(json_get "$raw_event" "source")
raw_type=$(json_get "$raw_event" "event_type")
if [[ -z "$raw_type" ]]; then
    raw_type=$(json_get "$raw_event" "type")
fi

if [[ "$raw_source" == "mirage" && "$raw_type" == "decoy_generated" ]]; then
    log_debug "normalize: ignoring mirage's own decoy_generated event"
    exit 4
fi

# Generate event_id
event_id=$(generate_event_id "$SEQ")

# Extract timestamp (prefer event's timestamp for replay reproducibility)
event_ts=$(json_get "$raw_event" "timestamp")
if [[ -z "$event_ts" ]]; then
    event_ts=$(json_get "$raw_event" "ts")
fi
if [[ -z "$event_ts" ]]; then
    event_ts=$(now_utc)
fi

# Extract payload fields for rule matching
cmd=$(json_get "$raw_event" "command")
if [[ -z "$cmd" ]]; then
    cmd=$(json_get "$raw_event" "cmd")
fi
resource=$(json_get "$raw_event" "resource")
if [[ -z "$resource" ]]; then
    resource=$(json_get "$raw_event" "path")
fi

matched_category=""
matched_stage=""
matched_rule=""

rules_file="${MIRAGE_CONFIG}/rules.conf"
if [[ -f "$rules_file" ]]; then
    # Match against rules.conf (first match wins)
    while IFS= read -r rline; do
        [[ -z "$rline" || "$rline" =~ ^[[:space:]]*# ]] && continue
        
        rtype=$(echo "$rline" | awk -F ' :: ' '{print $1}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        rpattern=$(echo "$rline" | awk -F ' :: ' '{print $2}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        rcat=$(echo "$rline" | awk -F ' :: ' '{print $3}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        rstage=$(echo "$rline" | awk -F ' :: ' '{print $4}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

        if [[ "$rtype" == "cmd" && -n "$cmd" ]]; then
            if [[ "$cmd" =~ $rpattern ]]; then
                matched_category="$rcat"
                matched_stage="$rstage"
                matched_rule="rule_${rcat}"
                break
            fi
        elif [[ "$rtype" == "file" && -n "$resource" ]]; then
            if [[ "$resource" =~ $rpattern || "/$resource" =~ $rpattern ]]; then
                matched_category="$rcat"
                matched_stage="$rstage"
                matched_rule="rule_${rcat}"
                break
            fi
        fi
    done < "$rules_file"
fi

# Check for canary tokens in the command from session's decoys.tsv
canary_found=""
decoy_found=""
registry=$(session_decoy_registry "$SESSION_ID")
if [[ -f "$registry" ]]; then
    # Check if resource matches a registered decoy
    if [[ -n "$resource" ]]; then
        d_match=$(grep -F "$resource" "$registry" 2>/dev/null | head -n1 || true)
        if [[ -n "$d_match" ]]; then
            decoy_found=$(echo "$d_match" | awk -F '\t' '{print $1}')
            canary_found=$(echo "$d_match" | awk -F '\t' '{if ($5 != "" && $5 != "NONE") print $5}')
        fi
    fi

    # Check if command contains any known canary token
    if [[ -z "$canary_found" && -n "$cmd" ]]; then
        while IFS=$'\t' read -r did _dreq _dcat _dpath dtok _dtime; do
            [[ -z "$dtok" || "$dtok" == "NONE" ]] && continue
            if [[ "$cmd" == *"$dtok"* ]]; then
                canary_found="$dtok"
                decoy_found="$did"
                raw_type="canary_seen"
                break
            fi
        done < "$registry"
    fi
fi

# Resolve approximate MITRE ATT&CK triage mapping from config/mitre.conf
matched_mitre_id=""
matched_mitre_name=""
mitre_file="${MIRAGE_CONFIG}/mitre.conf"
if [[ -f "$mitre_file" ]]; then
    while IFS= read -r mline; do
        [[ -z "$mline" || "$mline" =~ ^[[:space:]]*# ]] && continue
        mtype=$(echo "$mline" | awk -F ' :: ' '{print $1}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        mpat=$(echo "$mline" | awk -F ' :: ' '{print $2}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        mid=$(echo "$mline" | awk -F ' :: ' '{print $3}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        mname=$(echo "$mline" | awk -F ' :: ' '{print $4}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        if [[ "$mtype" == "cmd" && -n "$cmd" ]]; then
            if [[ "$cmd" =~ $mpat ]]; then
                matched_mitre_id="$mid"
                matched_mitre_name="$mname"
                break
            fi
        elif [[ "$mtype" == "file" && -n "$resource" ]]; then
            if [[ "$resource" =~ $mpat || "/$resource" =~ $mpat ]]; then
                matched_mitre_id="$mid"
                matched_mitre_name="$mname"
                break
            fi
        elif [[ "$mtype" == "category" && -n "$matched_category" ]]; then
            if [[ "$matched_category" == "$mpat" ]]; then
                matched_mitre_id="$mid"
                matched_mitre_name="$mname"
                break
            fi
        fi
    done < "$mitre_file"
fi

# Run the jq normalisation program
normalised=$(jq -c -L "$SCRIPT_DIR" \
    --arg event_id "$event_id" \
    --arg seq "$SEQ" \
    --arg session_id "$SESSION_ID" \
    --arg timestamp "$event_ts" \
    --arg raw_type "$raw_type" \
    --arg category "$matched_category" \
    --arg stage "$matched_stage" \
    --arg rule_code "$matched_rule" \
    --arg canary_id "$canary_found" \
    --arg decoy_id "$decoy_found" \
    --arg mitre_id "$matched_mitre_id" \
    --arg mitre_name "$matched_mitre_name" \
    -f "${SCRIPT_DIR}/normalize.jq" <<< "$raw_event" 2>/dev/null) || {
    log_error "normalize: jq normalisation failed for event seq=$SEQ"
    exit 3
}

# Validate required fields
for field in schema_version event_id seq session_id timestamp event_type source; do
    val=$(json_get "$normalised" "$field")
    if [[ -z "$val" ]]; then
        log_error "normalize: missing required field '$field'"
        exit 3
    fi
done

echo "$normalised"
