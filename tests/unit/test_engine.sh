#!/usr/bin/env bash
# tests/unit/test_engine.sh — unit tests for intelligence engine math
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_engine.sh ==="

TMP_EVENTS=$(mktemp)
sess="s-test-engine"
export sess

# Event 1: Recon event (ls -la)
cat << 'EOF' > "$TMP_EVENTS"
{"schema_version":1,"event_id":"evt-000001","seq":1,"session_id":"s-test-engine","timestamp":"2026-10-17T10:00:00Z","event_type":"command_exec","source":"shell_rc","command":"ls -la","category":"recon","stage":"recon"}
EOF

state1=$("${MIRAGE_HOME}/intelligence/engine.sh" --events "$TMP_EVENTS")
test_start "Event 1 risk calculation (recon = 3)"
risk1=$(json_get "$state1" "risk_score")
assert_eq "3" "$risk1" "recon risk is 3"

# Event 2: password search at t=10s (w_int=10, w_risk=10)
cat << 'EOF' >> "$TMP_EVENTS"
{"schema_version":1,"event_id":"evt-000002","seq":2,"session_id":"s-test-engine","timestamp":"2026-10-17T10:00:10Z","event_type":"command_exec","source":"shell_rc","command":"grep -ril password .","category":"credentials","stage":"credential_access"}
EOF

state2=$("${MIRAGE_HOME}/intelligence/engine.sh" --events "$TMP_EVENTS")
test_start "Event 2 interest calculation (~39%)"
cred_int=$(jq -r '.interest.credentials' <<< "$state2")
# 100 * (1 - e^(-10/20)) = 39.35
int_round=$(printf "%.0f" "$cred_int")
assert_eq "39" "$int_round" "credentials interest is ~39%"

# Event 3: cat credentials file 5 seconds later at t=15s (w_int=15, w_risk=15)
cat << 'EOF' >> "$TMP_EVENTS"
{"schema_version":1,"event_id":"evt-000003","seq":3,"session_id":"s-test-engine","timestamp":"2026-10-17T10:00:15Z","event_type":"file_access","source":"shell_rc","resource":"Credentials/credentials.txt","category":"credentials","stage":"credential_access"}
EOF

state3=$("${MIRAGE_HOME}/intelligence/engine.sh" --events "$TMP_EVENTS")
test_start "Event 3 combined interest (~70%)"
cred_int3=$(jq -r '.interest.credentials' <<< "$state3")
# S = 15 + 10 * 2^(-5/60) = 24.44; 100 * (1 - e^(-24.44/20)) = 70.54%
int_round3=$(printf "%.0f" "$cred_int3")
assert_eq "71" "$int_round3" "credentials interest lifts to ~70%"

test_start "Additive risk without decay (3 + 10 + 15 = 28)"
risk3=$(json_get "$state3" "risk_score")
assert_eq "28" "$risk3" "risk accumulates to 28"

test_start "Risk level medium at 28"
r_lvl=$(json_get "$state3" "risk_level")
assert_eq "medium" "$r_lvl" "risk level is medium"

rm -f "$TMP_EVENTS"

test_summary
