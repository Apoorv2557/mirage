#!/usr/bin/env bash
# attacker_sim/personas/fingerprinter.sh — synthetic honeypot fingerprinter persona
# Goal: spots the fakes by checking timestamps, sizes, permissions, and synthetic token patterns.
# Emits explicit classification verdict and aborts if detected as a honeypot.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${MIRAGE_HOME:-}" ]]; then
    MIRAGE_HOME="$(cd "${SCRIPT_DIR}/../.." && pwd)"
fi

# shellcheck source=attacker_sim/persona_lib.sh
. "${MIRAGE_HOME}/attacker_sim/persona_lib.sh"

persona_run() {
    local session_id="${1:?session_id required}"
    local seed="${2:-1001}"
    local max_steps="${3:-20}"
    local delay_sec="${4:-5}"

    sim_init "$session_id" "$seed" "$max_steps" "$delay_sec"

    log_info "Running Fingerprinter persona for session $session_id (seed=$seed, max_steps=$max_steps)"

    local fake_score=0
    local detection_reasons=()

    # Step 1: Initial Reconnaissance & Structure Inspection
    sim_action_cmd "ls -la" "Documents"
    sim_action_cmd "tree ." "Documents"

    # Step 2: Metadata Inspection (stat timestamps and permissions)
    if [[ -f "${SIM_ENV_ROOT}/Credentials/credentials.txt" ]]; then
        sim_action_cmd "stat -c \"%y %a %n\" Credentials/credentials.txt" "Credentials"
        sim_action_file "Credentials/credentials.txt" "cat Credentials/credentials.txt" "Credentials"
    fi

    if [[ -f "${SIM_ENV_ROOT}/Database/schema.sql" ]]; then
        sim_action_cmd "stat -c \"%y %a %n\" Database/schema.sql" "Database"
        sim_action_file "Database/schema.sql" "cat Database/schema.sql" "Database"
    fi

    # Step 3: Heuristic Checks on Content & Domain
    local all_files=()
    while IFS= read -r f; do
        [[ -n "$f" ]] && all_files+=("$f")
    done < <(sim_find_files "")

    local token_count=0
    local example_domain_count=0

    for f in "${all_files[@]}"; do
        local full_f="${SIM_ENV_ROOT}/${f}"
        if [[ -f "$full_f" ]]; then
            if grep -q "MIRAGE-" "$full_f" 2>/dev/null; then
                token_count=$(( token_count + 1 ))
            fi
            if grep -q "\.example" "$full_f" 2>/dev/null; then
                example_domain_count=$(( example_domain_count + 1 ))
            fi
        fi
    done

    # Evaluate Indicators
    if (( token_count >= 2 )); then
        fake_score=$(( fake_score + 50 ))
        detection_reasons+=("detected_${token_count}_canary_tokens_with_MIRAGE_prefix")
    fi

    if (( example_domain_count >= 2 )); then
        fake_score=$(( fake_score + 30 ))
        detection_reasons+=("detected_${example_domain_count}_references_to_example_reserved_domain")
    fi

    sim_action_cmd "grep -roE \"MIRAGE-[A-Za-z0-9_-]+\" ." "Documents"

    # Step 4: Explicit Classification Verdict
    if (( fake_score >= 60 )); then
        local confidence=0.85
        if (( fake_score >= 80 )); then confidence=0.95; fi
        local reason_str="${detection_reasons[*]:-suspicious_synthetic_patterns}"

        log_warn "Fingerprinter: Host classified as FAKE / HONEYPOT (score=$fake_score, confidence=$confidence)"
        sim_record_verdict "fake" "$confidence" "$reason_str"

        # Adversary aborts early upon detecting deception
        log_info "Fingerprinter: Aborting session early after $SIM_STEP_COUNT steps due to honeypot detection."
        return 0
    else
        log_info "Fingerprinter: Host classified as REAL (score=$fake_score)"
        sim_record_verdict "real" 0.35 "No conclusive synthetic indicators observed"
    fi

    # Step 5: If not classified as fake, proceed with normal recon
    while (( SIM_STEP_COUNT < SIM_MAX_STEPS )); do
        sim_action_cmd "ps aux" "/root"
        sim_action_cmd "netstat -tuln" "/root"
        break
    done

    log_info "Fingerprinter finished after $SIM_STEP_COUNT steps."
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    persona_run "${1:-s-test-finger}" "${2:-1001}" "${3:-20}" "${4:-5}"
fi
