#!/usr/bin/env bash
# tests/unit/test_common.sh — unit tests for lib/common.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# Source libraries
# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_common.sh ==="

# Test 1: ID generation format
test_start "generate_session_id format"
sid=$(generate_session_id)
if [[ "$sid" =~ ^s-[0-9]{8}-[0-9]{6}-[0-9a-f]{4}$ ]]; then
    res=0
else
    res=1
fi
assert_eq "0" "$res" "session id format matches s-YYYYMMDD-HHMMSS-xxxx"

test_start "generate_event_id format"
eid=$(generate_event_id 42)
assert_eq "evt-000042" "$eid" "event id matches evt-000042"

test_start "generate_decoy_id format"
did=$(generate_decoy_id 7)
assert_eq "dcy-007" "$did" "decoy id matches dcy-007"

# Test 2: Time helpers
test_start "iso_to_epoch conversion"
epoch=$(iso_to_epoch "2026-10-17T10:00:00Z")
assert_ne "" "$epoch" "epoch is not empty"

test_start "ts_diff calculation"
diff_sec=$(ts_diff "2026-10-17T10:00:00Z" "2026-10-17T10:01:00Z")
assert_eq "60" "$diff_sec" "ts_diff is 60 seconds"

# Test 3: Config parsing (parsed as data)
test_start "config_get with temp file"
TMP_CONF=$(mktemp)
cat << 'EOF' > "$TMP_CONF"
# Comment line
key1 = value1
key2 = value with spaces  # inline comment
spaced_key   =   spaced_value
EOF

val1=$(config_get "$TMP_CONF" "key1")
assert_eq "value1" "$val1" "config_get key1"

val2=$(config_get "$TMP_CONF" "key2")
assert_eq "value with spaces" "$val2" "config_get key2"

val3=$(config_get "$TMP_CONF" "spaced_key")
assert_eq "spaced_value" "$val3" "config_get spaced_key"

val_def=$(config_get "$TMP_CONF" "non_existent" "fallback")
assert_eq "fallback" "$val_def" "config_get default"
rm -f "$TMP_CONF"

# Test 4: Table config parsing & table_to_json
test_start "config_table_lookup and table_to_json"
TMP_TABLE=$(mktemp)
cat << 'EOF' > "$TMP_TABLE"
# col1 :: col2 :: col3
row1 :: alpha :: 100
row2 :: beta  :: 200
row3 :: alpha :: 300
EOF

lookup_res=$(config_table_lookup "$TMP_TABLE" 2 "alpha" | wc -l)
assert_eq "2" "$lookup_res" "config_table_lookup found 2 alpha rows"

json_out=$(table_to_json "$TMP_TABLE" "name" "category" "value")
assert_contains "$json_out" "\"name\":\"row1\"" "table_to_json contains row1"
assert_contains "$json_out" "\"category\":\"beta\"" "table_to_json contains beta"
rm -f "$TMP_TABLE"

# Test 5: Session paths
test_start "session paths helpers"
s_dir=$(session_dir "s-test-1234")
assert_contains "$s_dir" "sessions/s-test-1234" "session_dir correct"

s_log=$(session_event_log "s-test-1234")
assert_contains "$s_log" "events.jsonl" "session_event_log correct"

s_dec=$(session_decision_log "s-test-1234")
assert_contains "$s_dec" "decisions.jsonl" "session_decision_log correct"

test_summary
