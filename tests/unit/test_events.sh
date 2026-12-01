#!/usr/bin/env bash
# tests/unit/test_events.sh — unit tests for event normalisation
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_events.sh ==="

sess="s-20261017-100000-abcd"

# Test 1: Normalise command event
test_start "Normalise command event (recon)"
raw='{"source":"shell_rc","type":"command","command":"ls -la","dir":"Documents","timestamp":"2026-10-17T10:00:00Z"}'
norm=$(echo "$raw" | "${MIRAGE_HOME}/events/normalize.sh" "$sess" 1)
assert_eq "evt-000001" "$(json_get "$norm" "event_id")" "event_id matches"
assert_eq "command_exec" "$(json_get "$norm" "event_type")" "event_type is command_exec"
assert_eq "recon" "$(json_get "$norm" "category")" "category is recon"

# Test 2: Normalise credential grep
test_start "Normalise credential grep"
raw='{"source":"shell_rc","command":"grep -ril password .","timestamp":"2026-10-17T10:00:10Z"}'
norm=$(echo "$raw" | "${MIRAGE_HOME}/events/normalize.sh" "$sess" 2)
assert_eq "credentials" "$(json_get "$norm" "category")" "category is credentials"
assert_eq "credential_access" "$(json_get "$norm" "stage")" "stage is credential_access"

# Test 3: Normalise file access
test_start "Normalise file access to database file"
raw='{"source":"auditd","event_type":"file_access","resource":"Database/db_backup.sql","timestamp":"2026-10-17T10:00:20Z"}'
norm=$(echo "$raw" | "${MIRAGE_HOME}/events/normalize.sh" "$sess" 3)
assert_eq "database" "$(json_get "$norm" "category")" "category is database"
assert_eq "database_targeting" "$(json_get "$norm" "stage")" "stage is database_targeting"

# Test 4: Reject invalid JSON
test_start "Reject invalid JSON input (exit code 3)"
res=0
echo "NOT_JSON" | "${MIRAGE_HOME}/events/normalize.sh" "$sess" 4 2>/dev/null || res=$?
assert_eq "3" "$res" "rejected non-JSON with exit code 3"

# Test 5: Ignore mirage own decoy_generated event (exit code 4)
test_start "Ignore mirage own decoy_generated event (exit code 4)"
res=0
echo '{"source":"mirage","event_type":"decoy_generated","resource":"/foo"}' | "${MIRAGE_HOME}/events/normalize.sh" "$sess" 5 2>/dev/null || res=$?
assert_eq "4" "$res" "ignored mirage write with exit code 4"

test_summary
