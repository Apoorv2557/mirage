#!/usr/bin/env bash
# tests/unit/test_generator.sh — unit tests for decoy generator
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_generator.sh ==="

sess="s-test-generator-$(date +%s)"
"${MIRAGE_HOME}/core/session.sh" new adaptive "$sess" >/dev/null

test_start "Generate credentials decoys"
request='{"request_id":"req-001","session_id":"'"$sess"'","category":"credentials","destination":"","count":2,"mode":"single","event_ts":"2026-10-17T10:00:20Z"}'
res=$(echo "$request" | "${MIRAGE_HOME}/deception/generator.sh")

status=$(json_get "$res" "status")
assert_eq "ok" "$status" "generator status is ok"

created_count=$(jq '.created | length' <<< "$res")
assert_eq "2" "$created_count" "created 2 decoys"

# Verify files exist on disk and have MIRAGE- token
first_file=$(jq -r '.created[0].path' <<< "$res")
test_start "Verify generated decoy exists and contains MIRAGE- token"
if [[ -f "$first_file" ]]; then res_f=0; else res_f=1; fi
assert_eq "0" "$res_f" "decoy file exists on disk"

tok=$(jq -r '.created[0].token' <<< "$res")
if grep -q "$tok" "$first_file"; then tok_in_file=0; else tok_in_file=1; fi
assert_eq "0" "$tok_in_file" "canary token found in file content"

test_summary
