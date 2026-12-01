#!/usr/bin/env bash
# core/report.sh — Generate Markdown or HTML incident report for a MIRAGE session
# Usage: report.sh <session_id> [--format md|html]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

SESSION_ID=""
FORMAT="md"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --format)
            FORMAT="${2:?format required}"
            shift 2
            ;;
        -h|--help)
            echo "Usage: mirage report <session_id> [--format md|html]"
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
    log_error "Usage: mirage report <session_id> [--format md|html]"
    exit 1
fi

if [[ "$FORMAT" != "md" && "$FORMAT" != "html" ]]; then
    log_error "Invalid format '$FORMAT' (allowed: md, html)"
    exit 1
fi

s_dir=$(session_dir "$SESSION_ID")
if [[ ! -d "$s_dir" ]]; then
    log_error "Session not found: $SESSION_ID"
    exit 1
fi

ev_log=$(session_event_log "$SESSION_ID")
dec_log=$(session_decision_log "$SESSION_ID")
reg_file=$(session_decoy_registry "$SESSION_ID")
state_f=$(session_state_file "$SESSION_ID")
settings_f=$(session_settings_file "$SESSION_ID")
profile_f="${s_dir}/profile.json"

if [[ ! -f "$state_f" && -f "$ev_log" ]]; then
    "${MIRAGE_HOME}/intelligence/engine.sh" "$SESSION_ID" > "$state_f" 2>/dev/null || true
fi
if [[ ! -f "$profile_f" && -f "$state_f" ]]; then
    "${MIRAGE_HOME}/intelligence/profile.sh" "$SESSION_ID" > "$profile_f" 2>/dev/null || true
fi

state_json=$(cat "$state_f" 2>/dev/null || echo '{"risk_score":0,"risk_level":"low","event_count":0,"top":[],"interest":{},"mitre_techniques":[]}')
settings_json=$(cat "$settings_f" 2>/dev/null || echo '{"arm":"adaptive","status":"unknown","created_at":""}')
profile_json=$(cat "$profile_f" 2>/dev/null || echo '{"attacker_type":"Unknown","behavior_hint":{"classification":"likely interactive","confidence":"low"}}')
ioc_json=$("${SCRIPT_DIR}/iocs.sh" "$SESSION_ID" --format json)

arm=$(jq -r '.arm // "adaptive"' <<< "$settings_json")
source_kind=$(jq -r '.source // "local"' <<< "$settings_json")
created_at=$(jq -r '.created_at // "unknown"' <<< "$settings_json")
sess_status=$(jq -r '.status // "unknown"' <<< "$settings_json")

risk_score=$(jq -r '.risk_score // 0' <<< "$state_json")
risk_level=$(jq -r '.risk_level // "low"' <<< "$state_json")
event_count=$(jq -r '.event_count // 0' <<< "$state_json")
primary_cat=$(jq -r '.top[0] // "recon"' <<< "$state_json")
attacker_type=$(jq -r '.attacker_type // "Reconnaissance"' <<< "$profile_json")
behav_class=$(jq -r '.behavior_hint.classification // "likely interactive"' <<< "$profile_json")
behav_conf=$(jq -r '.behavior_hint.confidence // "low"' <<< "$profile_json")

decoy_total=0
if [[ -f "$reg_file" && -s "$reg_file" ]]; then
    decoy_total=$(wc -l < "$reg_file")
fi

canary_hits=$(jq '.canary_tokens_touched | length' <<< "$ioc_json")
decoys_touched_cnt=$(jq '.decoy_paths_touched | length' <<< "$ioc_json")

verdict="Session ${SESSION_ID} (${source_kind}, arm=${arm}, status=${sess_status}) recorded ${event_count} events and reached ${risk_level} risk (${risk_score}/100). MIRAGE inferred primary apparent interest in '${primary_cat}' (${attacker_type}) and classified interaction timing/repetition heuristically as ${behav_class} (${behav_conf} confidence). Out of ${decoy_total} planted decoys, ${decoys_touched_cnt} decoy path(s) were accessed and ${canary_hits} canary tripwire token(s) were triggered."

build_markdown() {
    cat << EOF
# MIRAGE Incident Report — ${SESSION_ID}

Generated: $(now_utc)  
Session Status: ${sess_status} | Arm: ${arm} | Source: ${source_kind} | Started: ${created_at}

## Verdict

${verdict}

## Risk & Interest Summary

- **Risk Score:** ${risk_score} / 100 (**${risk_level}**)
- **Primary Apparent Interest:** ${primary_cat} (${attacker_type})
- **Behavior Heuristic:** ${behav_class} (${behav_conf} confidence; heuristic based on inter-event timing and command repetition, not definitive attribution)

| Category | Apparent Interest (%) | Recent Count |
| :--- | ---: | ---: |
EOF
    jq -r '. as $st | ($st.interest // {}) | to_entries[] | "| \(.key) | \(.value) | \($st.recent[.key] // 0) |"' <<< "$state_json"

    cat << EOF

## Timeline of Events and Adaptations

| Timestamp (UTC) | Kind | Category / Trigger | Detail / Command / Outcome |
| :--- | :--- | :--- | :--- |
EOF
    if [[ -f "$ev_log" && -s "$ev_log" ]]; then
        jq -r '"| \(.timestamp // "-") | event:\(.event_type // "-") | \(.category // "-") | \((.command // .resource // "-")) |"' "$ev_log"
    fi
    if [[ -f "$dec_log" && -s "$dec_log" ]]; then
        jq -r '"| \(.event_ts // "-") | decision:\(.level // "-") (\(.status // "-")) | \(.trigger // "-") | \(.category // "-") -> \(.reason // "-") |"' "$dec_log"
    fi

    cat << EOF

## Decoys Planted and Touched

| Decoy ID | Request / Source | Category | Path | Touched |
| :--- | :--- | :--- | :--- | :--- |
EOF
    if [[ -f "$reg_file" && -s "$reg_file" ]]; then
        while IFS=$'\t' read -r did req cat dpath _dtok _dts; do
            [[ -z "$did" ]] && continue
            touched="no"
            if [[ -f "$ev_log" ]] && (grep -qF "\"decoy_id\":\"${did}\"" "$ev_log" 2>/dev/null || grep -qF "$dpath" "$ev_log" 2>/dev/null); then
                touched="YES"
            fi
            echo "| ${did} | ${req} | ${cat} | ${dpath} | ${touched} |"
        done < "$reg_file"
    else
        echo "| - | - | - | No decoys recorded | no |"
    fi

    cat << EOF

## Canary Hits

EOF
    if [[ "$canary_hits" -gt 0 ]]; then
        jq -r '.canary_tokens_touched[] | "- Canary token triggered: `\(.)`"' <<< "$ioc_json"
    else
        echo "No canary token hits recorded."
    fi

    cat << EOF

## MITRE ATT&CK Tags

> Note: **Approximate mapping for triage, not attribution.**

| Technique ID | Technique Name | Observed Events |
| :--- | :--- | ---: |
EOF
    mitre_cnt=$(jq '.mitre_techniques | length' <<< "$state_json")
    if [[ "$mitre_cnt" -gt 0 ]]; then
        jq -r '.mitre_techniques[] | "| \(.technique_id) | \(.technique_name) | \(.count) |"' <<< "$state_json"
    else
        echo "| - | No mapped techniques observed | 0 |"
    fi

    cat << EOF

## Extracted Indicators (IOCs)

- **Source IPs:** $(jq -r 'if (.source_ips | length) > 0 then (.source_ips | join(", ")) else "none" end' <<< "$ioc_json")
- **Usernames Tried:** $(jq -r 'if (.usernames_tried | length) > 0 then (.usernames_tried | join(", ")) else "none" end' <<< "$ioc_json")
- **Canary Tokens Touched:** $(jq -r 'if (.canary_tokens_touched | length) > 0 then (.canary_tokens_touched | join(", ")) else "none" end' <<< "$ioc_json")
- **Decoy Paths Touched:** $(jq -r 'if (.decoy_paths_touched | length) > 0 then (.decoy_paths_touched | join(", ")) else "none" end' <<< "$ioc_json")
- **Commands Run:** $(jq -r 'if (.commands_run | length) > 0 then (.commands_run | map("`" + . + "`") | join(", ")) else "none" end' <<< "$ioc_json")
EOF
}

html_escape() {
    awk '{
        gsub(/&/, "\\&amp;")
        gsub(/</, "\\&lt;")
        gsub(/>/, "\\&gt;")
        gsub(/"/, "\\&quot;")
        print
    }'
}

if [[ "$FORMAT" == "md" ]]; then
    out_file="${s_dir}/report.md"
    build_markdown > "$out_file"
    echo "$out_file"
else
    out_file="${s_dir}/report.html"
    md_tmp=$(mktemp)
    build_markdown > "$md_tmp"

    esc_sid=$(printf '%s' "$SESSION_ID" | html_escape)
    esc_verdict=$(printf '%s' "$verdict" | html_escape)
    esc_behav=$(printf '%s (%s confidence)' "$behav_class" "$behav_conf" | html_escape)

    interest_rows=$(jq -r '. as $st | ($st.interest // {}) | to_entries[] | "<tr><td>\(.key)</td><td>\(.value)%</td><td>\($st.recent[.key] // 0)</td></tr>"' <<< "$state_json")

    timeline_rows=""
    if [[ -f "$ev_log" && -s "$ev_log" ]]; then
        timeline_rows+=$(jq -r '"<tr><td>\(.timestamp // "-")</td><td>event:\(.event_type // "-")</td><td>\(.category // "-")</td><td>\((.command // .resource // "-") | @html)</td></tr>"' "$ev_log")
    fi
    if [[ -f "$dec_log" && -s "$dec_log" ]]; then
        timeline_rows+=$(jq -r '"<tr><td>\(.event_ts // "-")</td><td>decision:\(.level // "-") (\(.status // "-"))</td><td>\(.trigger // "-")</td><td>\(((.category // "-") + " -> " + (.reason // "-")) | @html)</td></tr>"' "$dec_log")
    fi

    decoy_rows=""
    if [[ -f "$reg_file" && -s "$reg_file" ]]; then
        while IFS=$'\t' read -r did req cat dpath _dtok _dts; do
            [[ -z "$did" ]] && continue
            touched="no"
            if [[ -f "$ev_log" ]] && (grep -qF "\"decoy_id\":\"${did}\"" "$ev_log" 2>/dev/null || grep -qF "$dpath" "$ev_log" 2>/dev/null); then
                touched="YES"
            fi
            esc_path=$(printf '%s' "$dpath" | html_escape)
            decoy_rows+="<tr><td>${did}</td><td>${req}</td><td>${cat}</td><td><code>${esc_path}</code></td><td>${touched}</td></tr>"$'\n'
        done < "$reg_file"
    fi

    mitre_rows=$(jq -r '.mitre_techniques[]? | "<tr><td>\(.technique_id)</td><td>\(.technique_name | @html)</td><td>\(.count)</td></tr>"' <<< "$state_json")
    [[ -z "$mitre_rows" ]] && mitre_rows="<tr><td colspan=\"3\">No mapped techniques observed</td></tr>"

    esc_ips=$(jq -r 'if (.source_ips | length) > 0 then (.source_ips | join(", ") | @html) else "none" end' <<< "$ioc_json")
    esc_users=$(jq -r 'if (.usernames_tried | length) > 0 then (.usernames_tried | join(", ") | @html) else "none" end' <<< "$ioc_json")
    esc_canaries=$(jq -r 'if (.canary_tokens_touched | length) > 0 then (.canary_tokens_touched | join(", ") | @html) else "none" end' <<< "$ioc_json")
    esc_dpaths=$(jq -r 'if (.decoy_paths_touched | length) > 0 then (.decoy_paths_touched | join(", ") | @html) else "none" end' <<< "$ioc_json")
    esc_cmds=$(jq -r 'if (.commands_run | length) > 0 then (.commands_run | join("; ") | @html) else "none" end' <<< "$ioc_json")

    rm -f "$md_tmp"

    cat << EOF > "$out_file"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<title>MIRAGE Incident Report — ${esc_sid}</title>
<style>
  body { font-family: system-ui, -apple-system, sans-serif; background: #0d1117; color: #e6edf3; margin: 2rem auto; max-width: 980px; line-height: 1.5; padding: 0 1rem; }
  h1, h2 { color: #f0f6fc; border-bottom: 1px solid #30363d; padding-bottom: 0.35rem; }
  .card { background: #161b22; border: 1px solid #30363d; border-radius: 8px; padding: 1rem 1.25rem; margin: 1rem 0; }
  .note { color: #8b949e; font-size: 0.9rem; }
  table { width: 100%; border-collapse: collapse; margin: 0.75rem 0; font-size: 0.92rem; }
  th, td { border: 1px solid #30363d; padding: 0.5rem 0.65rem; text-align: left; }
  th { background: #1f242c; }
  code { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.88rem; }
</style>
</head>
<body>
  <h1>MIRAGE Incident Report — <code>${esc_sid}</code></h1>
  <p class="note">Generated: $(now_utc) | Status: ${sess_status} | Arm: ${arm} | Source: ${source_kind}</p>

  <div class="card">
    <h2>Verdict</h2>
    <p>${esc_verdict}</p>
  </div>

  <div class="card">
    <h2>Risk &amp; Apparent Interest</h2>
    <p><strong>Risk Score:</strong> ${risk_score} / 100 (${risk_level}) &bull; <strong>Primary Interest:</strong> ${primary_cat} &bull; <strong>Behavior Heuristic:</strong> ${esc_behav}</p>
    <table>
      <thead><tr><th>Category</th><th>Interest (%)</th><th>Recent Count</th></tr></thead>
      <tbody>${interest_rows}</tbody>
    </table>
  </div>

  <div class="card">
    <h2>Timeline of Events and Adaptations</h2>
    <table>
      <thead><tr><th>Timestamp</th><th>Kind</th><th>Category / Trigger</th><th>Detail</th></tr></thead>
      <tbody>${timeline_rows}</tbody>
    </table>
  </div>

  <div class="card">
    <h2>Decoys Planted &amp; Touched (${decoys_touched_cnt} touched / ${decoy_total} planted, ${canary_hits} canary hits)</h2>
    <table>
      <thead><tr><th>Decoy ID</th><th>Source</th><th>Category</th><th>Path</th><th>Touched</th></tr></thead>
      <tbody>${decoy_rows}</tbody>
    </table>
  </div>

  <div class="card">
    <h2>MITRE ATT&amp;CK Tags</h2>
    <p class="note">Approximate mapping for triage, not attribution.</p>
    <table>
      <thead><tr><th>Technique ID</th><th>Technique Name</th><th>Count</th></tr></thead>
      <tbody>${mitre_rows}</tbody>
    </table>
  </div>

  <div class="card">
    <h2>Extracted Indicators (IOCs)</h2>
    <ul>
      <li><strong>Source IPs:</strong> <code>${esc_ips}</code></li>
      <li><strong>Usernames Tried:</strong> <code>${esc_users}</code></li>
      <li><strong>Canary Tokens Touched:</strong> <code>${esc_canaries}</code></li>
      <li><strong>Decoy Paths Touched:</strong> <code>${esc_dpaths}</code></li>
      <li><strong>Commands Run:</strong> <code>${esc_cmds}</code></li>
    </ul>
  </div>
</body>
</html>
EOF
    echo "$out_file"
fi
