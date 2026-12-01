#!/usr/bin/env bash
# tests/integration/test_dashboard_e2e.sh — End-to-end integration tests for dashboard & REST API
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_dashboard_e2e.sh (Dashboard E2E Integration & Security) ==="

test_start "Dashboard E2E Python Test Suite: Async jobs, session/experiment lifecycle, security validation"
e2e_out=$(python3 "${MIRAGE_HOME}/tests/integration/test_dashboard_e2e.py" 2>&1)
e2e_status=$?

if (( e2e_status != 0 )); then
    echo "$e2e_out" >&2
fi

assert_eq "0" "$e2e_status" "python test_dashboard_e2e.py exits with 0"
has_ok="no"
if [[ "$e2e_out" == *"OK"* ]]; then
    has_ok="yes"
fi
assert_eq "yes" "$has_ok" "all integration test cases in test_dashboard_e2e.py pass"

# Live server check for security headers and export endpoints
test_start "Live Server E2E Check: Security headers, JSON and CSV exports via live HTTP"
TEST_PORT=5892
MIRAGE_HOST="127.0.0.1" MIRAGE_PORT="$TEST_PORT" python3 "${MIRAGE_HOME}/dashboard/app.py" >/dev/null 2>&1 &
SERVER_PID=$!

cleanup_server() {
    if kill -0 "$SERVER_PID" 2>/dev/null; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
}
trap cleanup_server EXIT

ready=0
for _ in {1..30}; do
    if curl -s "http://127.0.0.1:${TEST_PORT}/api/health" >/dev/null 2>&1; then
        ready=1
        break
    fi
    sleep 0.1
done

assert_eq "1" "$ready" "Live dashboard server bound to port $TEST_PORT within 3 seconds"

if (( ready == 1 )); then
    # Test security headers
    headers=$(curl -sI "http://127.0.0.1:${TEST_PORT}/operate")
    assert_true "[[ '$headers' == *'X-Content-Type-Options: nosniff'* ]]" "X-Content-Type-Options header present"
    assert_true "[[ '$headers' == *'X-Frame-Options: SAMEORIGIN'* ]]" "X-Frame-Options header present"

    # Discover existing experiment or create lightweight test fixture
    exp_test_id=""
    for exp_candidate in "${MIRAGE_HOME}"/results/experiments/*; do
        if [[ -f "${exp_candidate}/summary.csv" && -f "${exp_candidate}/summary.json" ]]; then
            exp_test_id=$(basename "$exp_candidate")
            break
        fi
    done

    if [[ -z "$exp_test_id" ]]; then
        exp_test_id="exp_live_e2e_fixture"
        fix_dir="${MIRAGE_HOME}/results/experiments/${exp_test_id}"
        mkdir -p "$fix_dir"
        echo "experiment_id,run_id,arm,persona" > "${fix_dir}/summary.csv"
        echo "${exp_test_id},run-01,static_minimal,credential_hunter" >> "${fix_dir}/summary.csv"
        echo "{\"experiment_id\": \"${exp_test_id}\", \"total_runs\": 1, \"arms_summary\": []}" > "${fix_dir}/summary.json"
    fi

    # Test CSV export
    csv_out=$(curl -s "http://127.0.0.1:${TEST_PORT}/api/experiment/${exp_test_id}/export/csv")
    has_exp_header="no"
    if [[ "$csv_out" == *"experiment_id"* ]]; then
        has_exp_header="yes"
    fi
    assert_eq "yes" "$has_exp_header" "CSV export contains valid CSV headers"

    # Test JSON export
    json_out=$(curl -s "http://127.0.0.1:${TEST_PORT}/api/experiment/${exp_test_id}/export/json")
    has_exp_json="no"
    if [[ "$json_out" == *"$exp_test_id"* ]]; then
        has_exp_json="yes"
    fi
    assert_eq "yes" "$has_exp_json" "JSON export contains experiment record"
fi

cleanup_server
trap - EXIT

test_summary
