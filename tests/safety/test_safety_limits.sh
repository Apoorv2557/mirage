#!/usr/bin/env bash
# tests/safety/test_safety_limits.sh — verifies safety limits and validator gates
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_safety_limits.sh ==="

env_root=$(environment_root)
sess="s-test-safety-$(date +%s)"
"${MIRAGE_HOME}/core/session.sh" new adaptive "$sess" >/dev/null

# Test 1: Validator rejects path traversal (..)
test_start "Validator rejects path traversal with .."
v_res=0
"${MIRAGE_HOME}/deception/validator.sh" "${env_root}/../secret.txt" "$env_root" "$sess" "MIRAGE-test1" 40 2>/dev/null || v_res=$?
assert_eq "1" "$v_res" "rejected dotdot"

# Test 2: Validator rejects unauthorized extensions (.exe / .sh)
test_start "Validator rejects disallowed extension"
v_res=0
"${MIRAGE_HOME}/deception/validator.sh" "${env_root}/Documents/payload.exe" "$env_root" "$sess" "MIRAGE-test2" 40 2>/dev/null || v_res=$?
assert_eq "1" "$v_res" "rejected .exe"

# Test 3: Validator rejects overwrite of existing file
test_start "Validator rejects overwrite of existing file"
existing_file="${env_root}/Documents/welcome.txt"
v_res=0
"${MIRAGE_HOME}/deception/validator.sh" "$existing_file" "$env_root" "$sess" "MIRAGE-test3" 40 2>/dev/null || v_res=$?
assert_eq "1" "$v_res" "rejected existing file overwrite"

# Test 4: Controller suppresses duplicate trigger
test_start "Controller suppresses duplicate adaptation trigger"
state_trig='{"session_id":"'"$sess"'","ts":"2026-10-17T10:00:10Z","last_event_id":"evt-001","last_event_type":"command_exec","interest":{"credentials":50.0},"recent":{"credentials":1},"top":["credentials"],"context_dir":"Credentials","risk_score":10}'
dec1=$("${MIRAGE_HOME}/policy/controller.sh" "$sess" "$state_trig")
stat1=$(json_get "$dec1" "status")
assert_eq "approved" "$stat1" "first trigger approved"

# Immediate repeat of same trigger within cooldown & duplicate
dec2=$("${MIRAGE_HOME}/policy/controller.sh" "$sess" "$state_trig")
stat2=$(json_get "$dec2" "status")
assert_eq "suppressed" "$stat2" "duplicate trigger suppressed"

test_summary
