#!/usr/bin/env bash
# tests/lib/assert.sh — tiny assertion helpers for MIRAGE tests
# Source this file; never execute it directly.
set -euo pipefail

_TESTS_RUN=0
_TESTS_FAILED=0
_CURRENT_TEST=""

test_start() {
    _CURRENT_TEST="$1"
    _TESTS_RUN=$(( _TESTS_RUN + 1 ))
}

# shellcheck disable=SC2016
assert_eq() {
    local expected="$1"
    local actual="$2"
    local msg="${3:-expected '$expected' but got '$actual'}"

    if [[ "$expected" != "$actual" ]]; then
        echo "  FAIL [$_CURRENT_TEST]: $msg (expected: '$expected', got: '$actual')" >&2
        _TESTS_FAILED=$(( _TESTS_FAILED + 1 ))
        return 1
    fi
}

# shellcheck disable=SC2016
assert_ne() {
    local unexpected="$1"
    local actual="$2"
    local msg="${3:-expected value not to be '$unexpected'}"

    if [[ "$unexpected" == "$actual" ]]; then
        echo "  FAIL [$_CURRENT_TEST]: $msg (got '$actual')" >&2
        _TESTS_FAILED=$(( _TESTS_FAILED + 1 ))
        return 1
    fi
}

assert_true() {
    local condition="$1"
    local msg="${2:-condition was false}"

    if ! eval "$condition"; then
        echo "  FAIL [$_CURRENT_TEST]: $msg" >&2
        _TESTS_FAILED=$(( _TESTS_FAILED + 1 ))
        return 1
    fi
}

assert_false() {
    local condition="$1"
    local msg="${2:-condition was true, expected false}"

    if eval "$condition"; then
        echo "  FAIL [$_CURRENT_TEST]: $msg" >&2
        _TESTS_FAILED=$(( _TESTS_FAILED + 1 ))
        return 1
    fi
}

# shellcheck disable=SC2181
assert_success() {
    local msg="${1:-command failed unexpectedly}"
    if [[ $? -ne 0 ]]; then
        echo "  FAIL [$_CURRENT_TEST]: $msg" >&2
        _TESTS_FAILED=$(( _TESTS_FAILED + 1 ))
        return 1
    fi
}

# shellcheck disable=SC2016
assert_contains() {
    local haystack="$1"
    local needle="$2"
    local msg="${3:-expected '$haystack' to contain '$needle'}"

    if [[ "$haystack" != *"$needle"* ]]; then
        echo "  FAIL [$_CURRENT_TEST]: $msg" >&2
        _TESTS_FAILED=$(( _TESTS_FAILED + 1 ))
        return 1
    fi
}

test_summary() {
    echo "----------------------------------------"
    echo "Tests run: $_TESTS_RUN | Failed: $_TESTS_FAILED | Passed: $(( _TESTS_RUN - _TESTS_FAILED ))"
    if (( _TESTS_FAILED > 0 )); then
        echo "STATUS: FAILED"
        return 1
    else
        echo "STATUS: ALL PASSED"
        return 0
    fi
}
