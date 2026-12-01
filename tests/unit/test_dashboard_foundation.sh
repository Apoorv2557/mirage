#!/usr/bin/env bash
# tests/unit/test_dashboard_foundation.sh — tests for MIRAGE dashboard foundation (Checkpoint 3.1)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_dashboard_foundation.sh (Dashboard Foundation & Health API) ==="

# ---------------------------------------------------------------------------
# Test 1: Python Dashboard Unit Test Suites
# ---------------------------------------------------------------------------
test_start "Dashboard Unit Tests: Python test suite passes 100%"
py_out=$(python3 "${MIRAGE_HOME}/tests/unit/test_dashboard.py" 2>&1)
py_status=$?
assert_eq "0" "$py_status" "python test_dashboard.py exits with 0"
assert_true "[[ '$py_out' == *'OK'* ]]" "all unit test cases in test_dashboard.py pass"

test_start "Dashboard API Tests: REST API test suite passes 100%"
api_out=$(python3 "${MIRAGE_HOME}/tests/unit/test_dashboard_api.py" 2>&1)
api_status=$?
assert_eq "0" "$api_status" "python test_dashboard_api.py exits with 0"
assert_true "[[ '$api_out' == *'OK'* ]]" "all unit test cases in test_dashboard_api.py pass"

# ---------------------------------------------------------------------------
# Test 2: Live Localhost Binding and API Health Endpoint
# ---------------------------------------------------------------------------
test_start "Live Server Test: Flask binds to localhost and serves /api/health"
TEST_PORT=5891
MIRAGE_HOST="127.0.0.1" MIRAGE_PORT="$TEST_PORT" python3 "${MIRAGE_HOME}/dashboard/app.py" >/dev/null 2>&1 &
SERVER_PID=$!

cleanup_server() {
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup_server EXIT

# Wait up to 3s for server to bind
ready=0
for _ in {1..30}; do
    if curl -s "http://127.0.0.1:${TEST_PORT}/api/health" >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 0.1
done

assert_eq "1" "$ready" "dashboard server bound and responsive on localhost:${TEST_PORT}"

# Query /api/health
health_json=$(curl -s "http://127.0.0.1:${TEST_PORT}/api/health")
h_status=$(echo "$health_json" | jq -r '.data.status // .status')
h_version=$(echo "$health_json" | jq -r '.data.version // .version')
assert_eq "healthy" "$h_status" "health endpoint reports 'healthy'"
assert_eq "v2.0" "$h_version" "platform version is v2.0"

# Check security headers
headers=$(curl -s -I "http://127.0.0.1:${TEST_PORT}/operate")
assert_true "[[ '$headers' == *'X-Content-Type-Options: nosniff'* ]]" "X-Content-Type-Options header present"
assert_true "[[ '$headers' == *'X-Frame-Options: SAMEORIGIN'* ]]" "X-Frame-Options header present"
assert_true "[[ '$headers' == *'Content-Security-Policy'* ]]" "Content-Security-Policy header present"

# Check malicious input rejection
bad_code=$(curl -s -o /dev/null -w "%{http_code}" "http://127.0.0.1:${TEST_PORT}/session/..test..passwd")
assert_eq "400" "$bad_code" "path traversal parameter rejected with HTTP 400"

cleanup_server
trap - EXIT

echo "All dashboard foundation tests passed!"
exit 0
