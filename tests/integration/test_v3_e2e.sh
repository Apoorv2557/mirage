#!/usr/bin/env bash
# tests/integration/test_v3_e2e.sh — MIRAGE v3 End-to-End Integration Test Suite
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

echo "=== [TEST] MIRAGE v3 End-to-End Integration Suite ==="

# Execute Python E2E tests
python3 -m unittest "${SCRIPT_DIR}/test_v3_e2e.py"

echo "[PASS] MIRAGE v3 End-to-End Integration Suite Passed."
exit 0
