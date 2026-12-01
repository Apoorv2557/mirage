#!/usr/bin/env bash
# tests/unit/test_phase4_features.sh — Unit tests for Phase 4 (4a report, 4b iocs, 4c MITRE, 4d alerts, 4e profile)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_phase4_features.sh ==="

tmp_rt=$(mktemp -d)
tmp_cfg=$(mktemp -d)
cleanup_p4() {
    rm -rf "$tmp_rt" "$tmp_cfg"
}
trap cleanup_p4 EXIT

cp -r "${MIRAGE_HOME}/config/"* "${tmp_cfg}/"
# Allow alerts without inter-trigger wait when validating all triggers on rapid replay
sed -i 's/^rate_limit_seconds = .*/rate_limit_seconds = 0/' "${tmp_cfg}/alerts.conf"

# ---------------------------------------------------------------------------
# Setup: Replay enriched demo fixture in isolated runtime
# ---------------------------------------------------------------------------
sid="s-20261017-100000-p401"
env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/core/replay.sh" "${MIRAGE_HOME}/tests/fixtures/demo_session_ioc_canary.jsonl" "$sid" adaptive >/dev/null

s_dir="${tmp_rt}/sessions/${sid}"

# ---------------------------------------------------------------------------
# 4c: MITRE ATT&CK config + pipeline tags
# ---------------------------------------------------------------------------
test_start "4c: config/mitre.conf contains only the 8 permitted techniques"
allowed_re='^(T1083|T1082|T1033|T1552\.001|T1548\.003|T1110|T1078|T1005)$'
bad_ids=0
while IFS= read -r mline; do
    [[ -z "$mline" || "$mline" =~ ^[[:space:]]*# ]] && continue
    tid=$(echo "$mline" | awk -F ' :: ' '{print $3}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
    if [[ ! "$tid" =~ $allowed_re ]]; then
        bad_ids=$(( bad_ids + 1 ))
    fi
done < "${MIRAGE_HOME}/config/mitre.conf"
assert_eq "0" "$bad_ids" "zero unauthorized MITRE technique IDs in config/mitre.conf"

test_start "4c: Pipeline attaches MITRE tags to events and state.json"
ev_has_mitre=$(jq -s '[.[] | select(.mitre != null)] | length' "${s_dir}/events.jsonl")
assert_true "(( ev_has_mitre >= 5 ))" "events carry mitre mapping objects ($ev_has_mitre)"
st_note=$(jq -r '.mitre_note // ""' "${s_dir}/state.json")
assert_eq "approximate mapping for triage, not attribution" "$st_note" "state.json carries honest triage disclaimer"
st_tids=$(jq -r '[.mitre_techniques[].technique_id] | join(",")' "${s_dir}/state.json")
assert_contains "$st_tids" "T1110" "T1110 mapped from auth failures"
assert_contains "$st_tids" "T1552.001" "T1552.001 mapped from credential access"

# ---------------------------------------------------------------------------
# 4d: Alerts (log sink, triggers, dedupe, rate limit, no secrets)
# ---------------------------------------------------------------------------
test_start "4d: Alerts fired to alerts.log for canary_seen, first_decoy_touch, risk_threshold"
alerts_file="${tmp_rt}/alerts.log"
assert_true "[[ -f '$alerts_file' ]]" "runtime/alerts.log created"
alert_trigs=$(jq -r '.trigger' "$alerts_file" | sort -u | tr '\n' ',')
assert_contains "$alert_trigs" "canary_seen" "canary_seen alert recorded"
assert_contains "$alert_trigs" "first_decoy_touch" "first_decoy_touch alert recorded"
assert_contains "$alert_trigs" "risk_threshold" "risk_threshold alert recorded"

test_start "4d: Deduplication & secret protection in alerts.log"
canary_alert_cnt=$(jq -r 'select(.trigger == "canary_seen") | .trigger' "$alerts_file" | wc -l)
assert_eq "1" "$canary_alert_cnt" "canary_seen alert deduplicated per session"
if grep -q "MIRAGE-" "$alerts_file"; then has_secret=1; else has_secret=0; fi
assert_eq "0" "$has_secret" "canary token secret omitted from alerts.log messages"

test_start "4d: Rate limiting suppresses rapid follow-up triggers"
sed -i 's/^rate_limit_seconds = .*/rate_limit_seconds = 60/' "${tmp_cfg}/alerts.conf"
sid_rl="s-20261017-100000-rl01"
rm -f "${tmp_rt}/alerts.log"
env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/core/replay.sh" "${MIRAGE_HOME}/tests/fixtures/demo_session_ioc_canary.jsonl" "$sid_rl" adaptive >/dev/null
rl_count=$(wc -l < "${tmp_rt}/alerts.log")
assert_eq "1" "$rl_count" "rate_limit_seconds=60 limited rapid replay alerts to 1"

# ---------------------------------------------------------------------------
# 4b: IOC export (JSON and CSV, no plaintext passwords)
# ---------------------------------------------------------------------------
test_start "4b: bin/mirage iocs JSON export extracts IPs, users, canaries, cmds, decoy paths"
ioc_json=$(env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/bin/mirage" iocs "$sid" --format json)
assert_contains "$ioc_json" "198.51.100.42" "source_ips includes remote IP"
assert_contains "$ioc_json" "admin" "usernames_tried includes admin"
assert_contains "$ioc_json" "MIRAGE-" "canary_tokens_touched includes MIRAGE- token"
assert_contains "$ioc_json" "Credentials/credentials.txt" "decoy_paths_touched includes decoy path"

test_start "4b: bin/mirage iocs CSV export works cleanly"
ioc_csv=$(env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/bin/mirage" iocs "$sid" --format csv)
assert_contains "$ioc_csv" "type,value,session_id" "CSV header present"
assert_contains "$ioc_csv" "\"source_ip\",\"198.51.100.42\"" "CSV includes source_ip row"

# ---------------------------------------------------------------------------
# 4a: Incident report (Markdown & HTML)
# ---------------------------------------------------------------------------
test_start "4a: bin/mirage report generates report.md with all required sections"
md_path=$(env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/bin/mirage" report "$sid" --format md)
assert_true "[[ -f '$md_path' ]]" "report.md created"
md_txt=$(cat "$md_path")
assert_contains "$md_txt" "## Verdict" "Markdown contains Verdict"
assert_contains "$md_txt" "## Timeline of Events and Adaptations" "Markdown contains Timeline"
assert_contains "$md_txt" "Approximate mapping for triage, not attribution" "Markdown contains MITRE disclaimer"
assert_contains "$md_txt" "T1552.001" "Markdown contains MITRE techniques"

test_start "4a: bin/mirage report generates report.html"
html_path=$(env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/bin/mirage" report "$sid" --format html)
assert_true "[[ -f '$html_path' ]]" "report.html created"
html_txt=$(cat "$html_path")
assert_contains "$html_txt" "MIRAGE Incident Report" "HTML contains title"
assert_contains "$html_txt" "Approximate mapping for triage, not attribution" "HTML contains MITRE disclaimer"

# ---------------------------------------------------------------------------
# 4e: Human-vs-automation heuristic in intelligence/profile.sh
# ---------------------------------------------------------------------------
test_start "4e: Interactive fixture classified as likely interactive with metrics"
prof_inter=$(env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/intelligence/profile.sh" "$sid")
assert_eq "likely interactive" "$(jq -r '.behavior_hint.classification' <<< "$prof_inter")" "interactive session classified correctly"
assert_eq "true" "$(jq -r '.behavior_hint.is_heuristic' <<< "$prof_inter")" "documented as heuristic"

test_start "4e: Automated burst fixture classified as likely automated with metrics"
sid_auto="s-20261017-110000-au01"
env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/core/replay.sh" "${MIRAGE_HOME}/tests/fixtures/automated_burst.jsonl" "$sid_auto" static_minimal >/dev/null
prof_auto=$(env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_CONFIG="$tmp_cfg" \
    MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    "${MIRAGE_HOME}/intelligence/profile.sh" "$sid_auto")
assert_eq "likely automated" "$(jq -r '.behavior_hint.classification' <<< "$prof_auto")" "automated burst classified as likely automated"
assert_eq "high" "$(jq -r '.behavior_hint.confidence' <<< "$prof_auto")" "automated burst confidence is high"

test_summary
