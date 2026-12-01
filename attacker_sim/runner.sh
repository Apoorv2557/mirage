#!/usr/bin/env bash
# attacker_sim/runner.sh — single runner to execute a synthetic attacker persona
# Usage: runner.sh <persona> <session_id> [--seed S] [--steps N] [--delay D] [--config C]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "${MIRAGE_HOME:-}" ]]; then
    MIRAGE_HOME="$(cd "${SCRIPT_DIR}/.." && pwd)"
fi

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

usage() {
    cat << EOF
Usage: runner.sh <persona> <session_id> [options]

Personas:
  credential_hunter   Searches for credentials, keys, reuses tokens
  data_thief          Searches for databases, dumps, backups, follows hosts
  recon_privilege     Enumerates users, groups, sudo privileges, configuration
  fingerprinter       Inspects filesystem metadata to classify honeypot
  custom_attacker     Executes custom action sequence

Options:
  --seed S            Integer seed for deterministic PRNG (default: 1001)
  --steps N           Maximum action steps (default: 25)
  --delay D           Virtual seconds between actions (default: 5)
  --config C          Path to scenario config file (for custom_attacker)
EOF
    exit 1
}

if [[ $# -lt 2 ]]; then
    usage
fi

PERSONA="$1"
SESSION_ID="$2"
shift 2

SEED=1001
STEPS=25
DELAY=5
CONF=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --seed)
            SEED="$2"
            shift 2
            ;;
        --steps)
            STEPS="$2"
            shift 2
            ;;
        --delay)
            DELAY="$2"
            shift 2
            ;;
        --config)
            CONF="$2"
            shift 2
            ;;
        *)
            log_error "Unknown option: $1"
            usage
            ;;
    esac
done

PERSONA_SCRIPT="${SCRIPT_DIR}/personas/${PERSONA}.sh"
if [[ ! -f "$PERSONA_SCRIPT" ]]; then
    log_fatal "Persona script not found: $PERSONA_SCRIPT"
fi

# Ensure session exists
s_dir=$(session_dir "$SESSION_ID")
if [[ ! -d "$s_dir" ]]; then
    "${MIRAGE_HOME}/core/session.sh" new adaptive "$SESSION_ID" >/dev/null
fi

log_info "Initiating persona '$PERSONA' on session '$SESSION_ID' (seed=$SEED, steps=$STEPS)..."

# Execute persona
# shellcheck source=/dev/null
. "$PERSONA_SCRIPT"
persona_run "$SESSION_ID" "$SEED" "$STEPS" "$DELAY" "$CONF"

log_info "Persona '$PERSONA' completed. Generating profile..."
"${MIRAGE_HOME}/intelligence/profile.sh" "$SESSION_ID" 2>/dev/null || true

log_info "Attacker simulation finished successfully."
