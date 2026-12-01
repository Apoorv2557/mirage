#!/usr/bin/env bash
# core/health.sh — checks that required tools and directories are operational
# Usage: health.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

echo "=== MIRAGE Platform Health Check ==="

failures=0

check_cmd() {
    local cmd="$1"
    local required="$2"
    if command -v "$cmd" >/dev/null 2>&1; then
        printf '  [OK] %-15s found: %s\n' "$cmd" "$(command -v "$cmd")"
    else
        if [[ "$required" == "required" ]]; then
            printf '  [FAIL] %-15s NOT FOUND (Required)\n' "$cmd"
            failures=$(( failures + 1 ))
        else
            printf '  [WARN] %-15s not found (Optional)\n' "$cmd"
        fi
    fi
}

echo "Checking required core utilities:"
check_cmd bash required
check_cmd awk required
if command -v awk >/dev/null 2>&1; then
    if awk --version 2>&1 | grep -qi "GNU Awk"; then
        printf '  [OK] %-15s verified GNU Awk (gawk)\n' "awk-flavor"
    else
        printf '  [FAIL] %-15s NOT GNU awk (gawk) — install with: sudo apt-get install -y gawk\n' "awk-flavor"
        failures=$(( failures + 1 ))
    fi
fi
check_cmd grep required
check_cmd sed required
check_cmd jq required
check_cmd date required

echo "Checking optional / monitoring tools:"
check_cmd flock optional
check_cmd sha256sum optional
check_cmd inotifywait optional
check_cmd auditctl optional
check_cmd sqlite3 optional
check_cmd python3 optional
check_cmd shellcheck optional

echo "Checking workspace directories:"
for dir in config lib core events intelligence policy deception bin scripts examples; do
    if [[ -d "${MIRAGE_HOME}/${dir}" ]]; then
        printf '  [OK] directory %s exists\n' "$dir"
    else
        printf '  [FAIL] directory %s missing\n' "$dir"
        failures=$(( failures + 1 ))
    fi
done

echo "----------------------------------------"
if (( failures == 0 )); then
    echo "Health status: HEALTHY (All required components present)"
    exit 0
else
    echo "Health status: UNHEALTHY ($failures required checks failed)"
    exit 1
fi
