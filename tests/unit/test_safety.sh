#!/usr/bin/env bash
# tests/unit/test_safety.sh — unit tests for lib/safety.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# Source libraries
# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_safety.sh ==="

# Test 1: path_has_dotdot
test_start "path_has_dotdot detection"
if path_has_dotdot "/root/dir/../secret"; then res=0; else res=1; fi
assert_eq "0" "$res" "detects /../"

if path_has_dotdot "/root/dir/normal_file.txt"; then res=0; else res=1; fi
assert_eq "1" "$res" "accepts normal path"

# Test 2: path_inside containment
test_start "path_inside containment"
if path_inside "/env/root" "/env/root/docs/file.txt"; then res=0; else res=1; fi
assert_eq "0" "$res" "subpath is inside root"

if path_inside "/env/root" "/env/root"; then res=0; else res=1; fi
assert_eq "0" "$res" "exact root is inside root"

if path_inside "/env/root" "/etc/passwd"; then res=0; else res=1; fi
assert_eq "1" "$res" "external path /etc/passwd rejected"

if path_inside "/env/root" "/env/root_escape/file.txt"; then res=0; else res=1; fi
assert_eq "1" "$res" "prefix attack rejected"

# Test 3: validate_extension
test_start "validate_extension whitelist"
if validate_extension "credentials.txt" "txt,conf,sql"; then res=0; else res=1; fi
assert_eq "0" "$res" "txt extension allowed"

if validate_extension "backup.sql" "txt,conf,sql"; then res=0; else res=1; fi
assert_eq "0" "$res" "sql extension allowed"

if validate_extension "malicious.sh" "txt,conf,sql"; then res=0; else res=1; fi
assert_eq "1" "$res" "sh extension rejected"

if validate_extension "no_extension" "txt,conf,sql"; then res=0; else res=1; fi
assert_eq "1" "$res" "no extension rejected"

# Test 4: safe_path_check combined
test_start "safe_path_check combined function"
TMP_DIR=$(mktemp -d)
SAFE_FILE="${TMP_DIR}/test.txt"
if safe_path_check "$TMP_DIR" "$SAFE_FILE" "txt,conf" 2>/dev/null; then res=0; else res=1; fi
assert_eq "0" "$res" "safe path check passes"

BAD_EXT="${TMP_DIR}/test.exe"
if safe_path_check "$TMP_DIR" "$BAD_EXT" "txt,conf" 2>/dev/null; then res=0; else res=1; fi
assert_eq "1" "$res" "bad extension fails safe_path_check"

DOTDOT="${TMP_DIR}/../escape.txt"
if safe_path_check "$TMP_DIR" "$DOTDOT" "txt,conf" 2>/dev/null; then res=0; else res=1; fi
assert_eq "1" "$res" "dotdot fails safe_path_check"

rm -rf "$TMP_DIR"

test_summary
