#!/usr/bin/env bash
# tests/unit/test_remote_gateway.sh — Test Suite for Mode A Remote Deception Gateway
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

echo "=== [TEST] Remote Gateway Unit Tests ==="

# 1. Run Python unit tests
python3 -m unittest "${SCRIPT_DIR}/test_remote_gateway.py"

# 2. Test CLI gateway status command
status_out=$("${MIRAGE_HOME}/bin/mirage" gateway status || true)
if echo "$status_out" | grep -q "STATUS:"; then
    echo "[PASS] 'mirage gateway status' returned valid daemon status."
else
    echo "[FAIL] 'mirage gateway status' failed: $status_out" >&2
    exit 1
fi

echo "[PASS] All Remote Gateway Unit Tests Passed."
exit 0
