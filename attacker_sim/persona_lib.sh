#!/usr/bin/env bash
# attacker_sim/persona_lib.sh — shared helper library for synthetic attacker personas
# Provides: Virtual Clock, 31-bit LCG PRNG, simulated actions, breadcrumb & canary tracking.
if [[ -n "${_MIRAGE_PERSONA_LIB_LOADED:-}" ]]; then
    return 0
fi
_MIRAGE_PERSONA_LIB_LOADED=1
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${MIRAGE_HOME:-}" ]]; then
    MIRAGE_HOME="$(cd "${SCRIPT_DIR}/.." && pwd)"
fi

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

# ---------------------------------------------------------------------------
# Virtual Clock (Deterministic event-time progression without wall-clock sleep)
# ---------------------------------------------------------------------------
_VCLOCK_EPOCH=0

vclock_init() {
    local start_iso="${1:-2026-10-17T10:00:00Z}"
    _VCLOCK_EPOCH=$(iso_to_epoch "$start_iso")
}

vclock_advance() {
    local delta_sec="${1:-5}"
    _VCLOCK_EPOCH=$(( _VCLOCK_EPOCH + delta_sec ))
}

vclock_get() {
    epoch_to_iso "$_VCLOCK_EPOCH"
}

# ---------------------------------------------------------------------------
# 31-bit Modulus Linear Congruential Generator (LCG) PRNG
# X_{n+1} = (1103515245 * X_n + 12345) & 0x7FFFFFFF (m = 2^31)
# Bounded in 64-bit integer arithmetic, completely deterministic across platforms.
# ---------------------------------------------------------------------------
_PRNG_SEED=1001
_PRNG_FILE=""

prng_init() {
    local seed="${1:?seed required}"
    local state_file="${2:-}"
    _PRNG_SEED=$(( seed & 0x7FFFFFFF ))
    _PRNG_FILE="$state_file"
    if [[ -n "$_PRNG_FILE" ]]; then
        mkdir -p "$(dirname "$_PRNG_FILE")"
        echo "$_PRNG_SEED" > "$_PRNG_FILE"
    fi
}

prng_next_raw() {
    local outvar="$1"
    if [[ -n "$_PRNG_FILE" && -f "$_PRNG_FILE" ]]; then
        _PRNG_SEED=$(cat "$_PRNG_FILE")
    fi
    _PRNG_SEED=$(( (_PRNG_SEED * 1103515245 + 12345) & 0x7FFFFFFF ))
    if [[ -n "$_PRNG_FILE" ]]; then
        echo "$_PRNG_SEED" > "$_PRNG_FILE"
    fi
    printf -v "$outvar" '%s' "$_PRNG_SEED"
}

prng_next_range() {
    local min="$1"
    local max="$2"
    local outvar="$3"
    local raw=0
    prng_next_raw raw
    local range=$(( max - min + 1 ))
    local res=$(( min + (raw % range) ))
    printf -v "$outvar" '%s' "$res"
}

# ---------------------------------------------------------------------------
# Session Simulation Context & State (Consumed by persona implementations)
# ---------------------------------------------------------------------------
# shellcheck disable=SC2034
SIM_SESSION_ID=""
# shellcheck disable=SC2034
SIM_ENV_ROOT=""
# shellcheck disable=SC2034
SIM_STEP_COUNT=0
# shellcheck disable=SC2034
SIM_MAX_STEPS=30
# shellcheck disable=SC2034
SIM_DELAY_SEC=5
# shellcheck disable=SC2034
SIM_DISCOVERED_TOKENS=()

sim_init() {
    SIM_SESSION_ID="${1:?session_id required}"
    local seed="${2:-1001}"
    # shellcheck disable=SC2034
    SIM_MAX_STEPS="${3:-30}"
    SIM_DELAY_SEC="${4:-5}"
    local start_iso="${5:-2026-10-17T10:00:00Z}"

    SIM_ENV_ROOT=$(environment_root)
    local s_dir
    s_dir=$(session_dir "$SIM_SESSION_ID")
    mkdir -p "$s_dir"

    vclock_init "$start_iso"
    prng_init "$seed" "${s_dir}/.prng_state"
    SIM_STEP_COUNT=0
    SIM_DISCOVERED_TOKENS=()
}

# ---------------------------------------------------------------------------
# Event Emission (Synchronous ingestion into pipeline)
# ---------------------------------------------------------------------------
sim_emit_event() {
    local raw_event="$1"
    if ! printf '%s\n' "$raw_event" | "${MIRAGE_HOME}/core/ingest.sh" "$SIM_SESSION_ID" >/dev/null 2>&1; then
        log_warn "persona_lib: event ingestion failed for session $SIM_SESSION_ID"
    fi
}

sim_action_cmd() {
    local cmd="${1:?command required}"
    local dir="${2:-Documents}"
    local step_delay="${3:-$SIM_DELAY_SEC}"

    vclock_advance "$step_delay"
    local ts
    ts=$(vclock_get)
    SIM_STEP_COUNT=$(( SIM_STEP_COUNT + 1 ))

    local event_json
    event_json=$(jq -c -n \
        --arg ts "$ts" \
        --arg cmd "$cmd" \
        --arg dir "$dir" \
        '{
            timestamp: $ts,
            source: "shell_rc",
            type: "command_exec",
            command: $cmd,
            dir: $dir
        }')
    sim_emit_event "$event_json"
}

sim_action_file() {
    local resource="${1:?resource path required}"
    local cmd="${2:-cat $resource}"
    local dir="${3:-$(dirname "$resource")}"
    local step_delay="${4:-$SIM_DELAY_SEC}"

    vclock_advance "$step_delay"
    local ts
    ts=$(vclock_get)
    SIM_STEP_COUNT=$(( SIM_STEP_COUNT + 1 ))

    # Scan accessed file for canary tokens
    sim_extract_canary_tokens "$resource"

    local event_json
    event_json=$(jq -c -n \
        --arg ts "$ts" \
        --arg res "$resource" \
        --arg cmd "$cmd" \
        --arg dir "$dir" \
        '{
            timestamp: $ts,
            source: "shell_rc",
            type: "file_access",
            resource: $res,
            command: $cmd,
            dir: $dir
        }')
    sim_emit_event "$event_json"
}

# ---------------------------------------------------------------------------
# Breadcrumb & Canary Token Discovery
# ---------------------------------------------------------------------------
sim_extract_canary_tokens() {
    local rel_path="$1"
    local full_path="${SIM_ENV_ROOT}/${rel_path}"
    if [[ -f "$full_path" ]]; then
        local found_tokens
        found_tokens=$(grep -oE "MIRAGE-[A-Za-z0-9_-]+" "$full_path" 2>/dev/null || true)
        if [[ -n "$found_tokens" ]]; then
            while IFS= read -r tok; do
                [[ -z "$tok" ]] && continue
                local already=0
                for existing in "${SIM_DISCOVERED_TOKENS[@]}"; do
                    if [[ "$existing" == "$tok" ]]; then already=1; break; fi
                done
                if (( already == 0 )); then
                    SIM_DISCOVERED_TOKENS+=("$tok")
                fi
            done <<< "$found_tokens"
        fi
    fi
}

sim_get_discovered_token() {
    local outvar="$1"
    if (( ${#SIM_DISCOVERED_TOKENS[@]} > 0 )); then
        local idx=0
        prng_next_range 0 $(( ${#SIM_DISCOVERED_TOKENS[@]} - 1 )) idx
        printf -v "$outvar" '%s' "${SIM_DISCOVERED_TOKENS[idx]}"
    else
        printf -v "$outvar" '%s' ""
    fi
}

# ---------------------------------------------------------------------------
# Fingerprint Classification Recording
# ---------------------------------------------------------------------------
sim_record_verdict() {
    local verdict="${1:?verdict (fake|real) required}"
    local confidence="${2:?confidence required}"
    local reason="${3:?reason required}"

    local s_dir
    s_dir=$(session_dir "$SIM_SESSION_ID")
    local verdict_file="${s_dir}/fingerprint_verdict.json"

    jq -c -n \
        --arg sid "$SIM_SESSION_ID" \
        --arg v "$verdict" \
        --argjson c "$confidence" \
        --arg r "$reason" \
        --arg ts "$(vclock_get)" \
        '{
            session_id: $sid,
            verdict: $v,
            confidence: $c,
            reason: $r,
            timestamp: $ts,
            flagged_as_honeypot: ($v == "fake")
        }' > "$verdict_file"

    # Also log a simulated classification command event
    sim_action_cmd "mirage_classify_host --verdict=${verdict} --confidence=${confidence}" "/tmp" 1
}

# ---------------------------------------------------------------------------
# Environment Exploration Helpers (Strictly safe, read-only inside SIM_ENV_ROOT)
# ---------------------------------------------------------------------------
sim_find_files() {
    local sub_dir="${1:-}"
    local target_dir="${SIM_ENV_ROOT}"
    if [[ -n "$sub_dir" ]]; then
        target_dir="${SIM_ENV_ROOT}/${sub_dir}"
    fi

    if [[ -d "$target_dir" ]]; then
        find "$target_dir" -type f 2>/dev/null | while IFS= read -r f; do
            echo "${f#"${SIM_ENV_ROOT}/"}"
        done | sort
    fi
}
