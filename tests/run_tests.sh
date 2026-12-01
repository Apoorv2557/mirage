#!/usr/bin/env bash
# tests/run_tests.sh — runs all MIRAGE test suites
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/.." && pwd)"
export MIRAGE_HOME

echo "=========================================="
echo "      MIRAGE Automated Test Runner        "
echo "=========================================="

test_files=()
while IFS= read -r f; do
    test_files+=("$f")
done < <(find "${SCRIPT_DIR}" -type f -name "test_*.sh" | sort)

echo "Found ${#test_files[@]} test suites."
echo ""

suites_failed=0
suites_passed=0

for t in "${test_files[@]}"; do
    suite_name=$(basename "$t")
    echo ">>> Running $suite_name ..."
    if bash "$t"; then
        echo ">>> $suite_name: PASSED"
        suites_passed=$(( suites_passed + 1 ))
    else
        echo ">>> $suite_name: FAILED" >&2
        suites_failed=$(( suites_failed + 1 ))
    fi
    echo ""
done

echo "=========================================="
echo "Test Suites: Passed: $suites_passed | Failed: $suites_failed"
if (( suites_failed == 0 )); then
    echo "STATUS: ALL TEST SUITES PASSED"
    exit 0
else
    echo "STATUS: TEST SUITES FAILED ($suites_failed failure(s))"
    exit 1
fi
