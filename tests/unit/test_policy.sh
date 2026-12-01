#!/usr/bin/env bash
# tests/unit/test_policy.sh — unit tests for evaluate.sh, controller.sh, and gawk checks
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_policy.sh ==="

# Test 1: L1 policy triggers when interest >= 40%
test_start "Policy evaluation triggers L1 at 40%"
state_l1='{"session_id":"s-test","last_event_id":"evt-001","last_event_type":"command_exec","interest":{"credentials":45.0,"database":10.0},"recent":{"credentials":1},"top":["credentials"]}'
rules_out=$(echo "$state_l1" | "${MIRAGE_HOME}/policy/evaluate.sh")
has_l1=$(jq '[.[] | select(.level == "L1" and .category == "credentials")] | length' <<< "$rules_out")
assert_eq "1" "$has_l1" "L1 triggered for credentials"

# Test 2: L2 policy triggers when interest >= 70% and recent >= 3
test_start "Policy evaluation triggers L2 at 70% with recent >= 3"
state_l2='{"session_id":"s-test","last_event_id":"evt-002","last_event_type":"command_exec","interest":{"credentials":75.0,"database":10.0},"recent":{"credentials":3},"top":["credentials"]}'
rules_out2=$(echo "$state_l2" | "${MIRAGE_HOME}/policy/evaluate.sh")
has_l2=$(jq '[.[] | select(.level == "L2" and .category == "credentials")] | length' <<< "$rules_out2")
assert_eq "1" "$has_l2" "L2 triggered for credentials"

# Test 3: L3 triggers on canary token seen
test_start "Policy evaluation triggers L3 on canary_seen"
state_l3='{"session_id":"s-test","last_event_id":"evt-003","last_event_type":"canary_seen","interest":{"credentials":80.0},"recent":{"credentials":4},"top":["credentials"]}'
rules_out3=$(echo "$state_l3" | "${MIRAGE_HOME}/policy/evaluate.sh")
has_l3=$(jq '[.[] | select(.level == "L3")] | length' <<< "$rules_out3")
assert_eq "1" "$has_l3" "L3 triggered on canary token"

# Test 4: Demo session replay succeeds for every approved decision with no validation_failed
test_start "Replay examples/demo_session.jsonl has no validation_failed on approved decisions"
tmp_rt=$(mktemp -d)
env -i PATH="$PATH" HOME="$HOME" MIRAGE_HOME="$MIRAGE_HOME" MIRAGE_RUNTIME="$tmp_rt" MIRAGE_ENV_ROOT="${tmp_rt}/environment" \
    bash "${MIRAGE_HOME}/core/replay.sh" "${MIRAGE_HOME}/examples/demo_session.jsonl" "s-demo-policy-test" "adaptive" >/dev/null 2>&1

dec_log="${tmp_rt}/sessions/s-demo-policy-test/decisions.jsonl"
assert_true "test -f '$dec_log'" "decisions.jsonl created for demo replay"
approved_cnt=$(jq -s '[.[] | select(.status == "approved")] | length' "$dec_log")
assert_true "(( $approved_cnt > 0 ))" "At least one decision approved during demo replay"
failed_cnt=$(jq -s '[.[] | select(.status == "approved") | select(.result.status != "ok" or ((.result.failures // []) | tostring | contains("validation_failed")))] | length' "$dec_log")
assert_eq "0" "$failed_cnt" "Zero approved decisions have validation_failed or error status"
bad_dest_cnt=$(jq -s '[.[] | select(.status == "approved" and (.destination | startswith("/root")))] | length' "$dec_log")
assert_eq "0" "$bad_dest_cnt" "Controller never uses /root attacker cwd as decoy destination"
rm -rf "$tmp_rt"

# Test 5: check_dependencies.sh and health.sh verify awk is GNU awk (gawk)
test_start "check_dependencies.sh & health.sh detect non-GNU awk and accept GNU awk"
stub_bin=$(mktemp -d)
cat > "${stub_bin}/awk" << 'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
    echo "mawk 1.3.4"
    exit 0
fi
exec /usr/bin/awk "$@"
EOF
chmod +x "${stub_bin}/awk"

set +e
mawk_dep_out=$(PATH="${stub_bin}:${PATH}" "${MIRAGE_HOME}/scripts/check_dependencies.sh" 2>&1)
mawk_dep_rc=$?
mawk_hlth_out=$(PATH="${stub_bin}:${PATH}" "${MIRAGE_HOME}/core/health.sh" 2>&1)
mawk_hlth_rc=$?
set -e
assert_ne "0" "$mawk_dep_rc" "check_dependencies.sh fails on mawk"
assert_contains "$mawk_dep_out" "apt-get install" "check_dependencies.sh prints apt install hint"
assert_ne "0" "$mawk_hlth_rc" "health.sh fails on mawk"
assert_contains "$mawk_hlth_out" "apt-get install" "health.sh prints apt install hint"

cat > "${stub_bin}/awk" << 'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--version" ]]; then
    echo "GNU Awk 5.2.1"
    exit 0
fi
exec /usr/bin/awk "$@"
EOF
chmod +x "${stub_bin}/awk"
gawk_hlth_out=$(PATH="${stub_bin}:${PATH}" "${MIRAGE_HOME}/core/health.sh" 2>&1)
assert_contains "$gawk_hlth_out" "HEALTHY" "health.sh passes with GNU Awk"
rm -rf "$stub_bin"

test_summary
