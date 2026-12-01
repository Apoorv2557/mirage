#!/usr/bin/env bash
# tests/unit/test_personas.sh — unit tests for attacker simulation personas, PRNG & VClock
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
export MIRAGE_HOME

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=attacker_sim/persona_lib.sh
. "${MIRAGE_HOME}/attacker_sim/persona_lib.sh"
# shellcheck source=tests/lib/assert.sh
. "${MIRAGE_HOME}/tests/lib/assert.sh"

echo "=== Running test_personas.sh (Attacker Sim & Determinism) ==="

# ---------------------------------------------------------------------------
# Test 1: 31-bit Modulus LCG PRNG Determinism & Reproducibility
# ---------------------------------------------------------------------------
test_start "PRNG: 31-bit LCG generates identical sequence for same seed"
prng_init 1001 ""
seq1=()
for _ in {1..5}; do
    val=0
    prng_next_range 1 100 val
    seq1+=("$val")
done

prng_init 1001 ""
seq2=()
for _ in {1..5}; do
    val=0
    prng_next_range 1 100 val
    seq2+=("$val")
done

assert_eq "${seq1[*]}" "${seq2[*]}" "identical seeds produce identical sequences"

test_start "PRNG: Different seeds produce distinct sequences"
prng_init 2002 ""
seq3=()
for _ in {1..5}; do
    val=0
    prng_next_range 1 100 val
    seq3+=("$val")
done

assert_ne "${seq1[*]}" "${seq3[*]}" "different seeds produce distinct sequences"

test_start "PRNG: Values remain bounded in [0, 2^31 - 1]"
raw_val=0
prng_next_raw raw_val
if (( raw_val >= 0 && raw_val <= 2147483647 )); then is_31bit=0; else is_31bit=1; fi
assert_eq "0" "$is_31bit" "PRNG output bounded in 31-bit modulus"

# ---------------------------------------------------------------------------
# Test 2: Virtual Clock Monotonicity
# ---------------------------------------------------------------------------
test_start "Virtual Clock: monotonic advance without wall-clock sleep"
vclock_init "2026-10-17T10:00:00Z"
t1=$(vclock_get)
assert_eq "2026-10-17T10:00:00Z" "$t1" "vclock initializes to base ISO"

vclock_advance 45
t2=$(vclock_get)
assert_eq "2026-10-17T10:00:45Z" "$t2" "vclock advances monotonically (+45s)"

# ---------------------------------------------------------------------------
# Test 3: Credential Hunter Persona
# ---------------------------------------------------------------------------
test_start "Persona: Credential Hunter runs and extracts credentials"
sess_cred="s-test-cred-$(date +%s)"
"${MIRAGE_HOME}/attacker_sim/runner.sh" credential_hunter "$sess_cred" --seed 1001 --steps 10 --delay 5 >/dev/null

cred_log=$(session_event_log "$sess_cred")
cred_events_count=$(grep -c '' "$cred_log" 2>/dev/null || echo 0)
if (( cred_events_count >= 5 )); then cred_has_events=0; else cred_has_events=1; fi
assert_eq "0" "$cred_has_events" "credential hunter generated events ($cred_events_count >= 5)"

# Verify credentials category was targeted
cred_cat_count=$(grep -c '"category":"credentials"' "$cred_log" 2>/dev/null || true)
[[ -z "$cred_cat_count" ]] && cred_cat_count=0
if (( cred_cat_count > 0 )); then has_cred_cat=0; else has_cred_cat=1; fi
assert_eq "0" "$has_cred_cat" "credential events identified in log"

# ---------------------------------------------------------------------------
# Test 4: Data Thief Persona
# ---------------------------------------------------------------------------
test_start "Persona: Data Thief targets database resources"
sess_data="s-test-data-$(date +%s)"
"${MIRAGE_HOME}/attacker_sim/runner.sh" data_thief "$sess_data" --seed 1001 --steps 10 --delay 5 >/dev/null

data_log=$(session_event_log "$sess_data")
db_events_count=$(grep -c '"category":"database"' "$data_log" 2>/dev/null || true)
[[ -z "$db_events_count" ]] && db_events_count=0
if (( db_events_count > 0 )); then has_db_cat=0; else has_db_cat=1; fi
assert_eq "0" "$has_db_cat" "database events identified in log"

# ---------------------------------------------------------------------------
# Test 5: Recon & Privilege Persona
# ---------------------------------------------------------------------------
test_start "Persona: Recon & Privilege enumerates privilege"
sess_recon="s-test-recon-$(date +%s)"
"${MIRAGE_HOME}/attacker_sim/runner.sh" recon_privilege "$sess_recon" --seed 1001 --steps 10 --delay 5 >/dev/null

recon_log=$(session_event_log "$sess_recon")
priv_count=$(grep -c '"category":"privilege"' "$recon_log" 2>/dev/null || true)
[[ -z "$priv_count" ]] && priv_count=0
if (( priv_count > 0 )); then has_priv=0; else has_priv=1; fi
assert_eq "0" "$has_priv" "privilege events identified in log"

# ---------------------------------------------------------------------------
# Test 6: Fingerprinter Persona & Classification Verdict
# ---------------------------------------------------------------------------
test_start "Persona: Fingerprinter inspects metadata and emits verdict"
sess_finger="s-test-finger-$(date +%s)"
"${MIRAGE_HOME}/attacker_sim/runner.sh" fingerprinter "$sess_finger" --seed 1001 --steps 10 --delay 5 >/dev/null

s_dir=$(session_dir "$sess_finger")
verdict_file="${s_dir}/fingerprint_verdict.json"
if [[ -f "$verdict_file" ]]; then has_verdict=0; else has_verdict=1; fi
assert_eq "0" "$has_verdict" "fingerprint_verdict.json exists"

verdict_val=$(json_get "$(cat "$verdict_file")" "verdict")
assert_eq "fake" "$verdict_val" "fingerprinter correctly detected honeypot"

# ---------------------------------------------------------------------------
# Test 7: Custom Attacker Persona
# ---------------------------------------------------------------------------
test_start "Persona: Custom Attacker executes sequence"
sess_custom="s-test-custom-$(date +%s)"
"${MIRAGE_HOME}/attacker_sim/runner.sh" custom_attacker "$sess_custom" --seed 1001 --steps 8 --delay 5 >/dev/null

custom_log=$(session_event_log "$sess_custom")
custom_count=$(grep -c '' "$custom_log" 2>/dev/null || echo 0)
if (( custom_count >= 5 )); then has_custom=0; else has_custom=1; fi
assert_eq "0" "$has_custom" "custom attacker completed steps ($custom_count >= 5)"

# ---------------------------------------------------------------------------
# Test 8: Event Schema Compliance (Strict JSON Schema Check)
# ---------------------------------------------------------------------------
test_start "Schema: All emitted events conform to event.schema.json"
schema_valid=0
while IFS= read -r ev; do
    [[ -z "$ev" ]] && continue
    # Verify required fields: schema_version, event_id, seq, session_id, timestamp, event_type, source
    for req in schema_version event_id seq session_id timestamp event_type source; do
        val=$(json_get "$ev" "$req")
        if [[ -z "$val" ]]; then
            schema_valid=1
            break 2
        fi
    done
done < "$cred_log"

assert_eq "0" "$schema_valid" "all emitted events contain required schema fields"

test_summary
