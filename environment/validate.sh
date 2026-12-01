#!/usr/bin/env bash
# environment/validate.sh — checks environment tree completeness and safety
# Usage: validate.sh [session_id]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

env_root=$(environment_root)

if [[ ! -d "$env_root" ]]; then
    log_error "validate: environment root $env_root does not exist"
    exit 1
fi

errors=0

# Check required 6 directories
for sub in Documents Projects Backups Credentials Database SSH; do
    dir="${env_root}/${sub}"
    if [[ ! -d "$dir" ]]; then
        log_error "validate: required directory missing: $dir"
        errors=$(( errors + 1 ))
    fi
done

# Check that all files inside env_root are safe
while IFS= read -r f; do
    if ! path_inside "$env_root" "$f"; then
        log_error "validate: file outside root: $f"
        errors=$(( errors + 1 ))
    fi
    if has_symlink "$f"; then
        log_error "validate: symlink detected: $f"
        errors=$(( errors + 1 ))
    fi
done < <(find "$env_root" -type f)

# Verify at least one file contains the word 'password'
if ! grep -rqi "password" "$env_root" 2>/dev/null; then
    log_error "validate: no file contains 'password' in seed tree"
    errors=$(( errors + 1 ))
fi

if (( errors == 0 )); then
    log_info "validate: environment tree is valid and safe."
    exit 0
else
    log_error "validate: $errors validation error(s) found in environment"
    exit 1
fi
