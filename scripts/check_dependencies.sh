#!/usr/bin/env bash
# scripts/check_dependencies.sh — lists required and optional tools for Ubuntu/Linux
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

echo "=================================================="
echo "      MIRAGE Linux Dependency Checker             "
echo "=================================================="

missing_req=0
missing_opt=0

check() {
    local name="$1"
    local req="$2"
    local pkg="$3"
    if command -v "$name" >/dev/null 2>&1; then
        printf '  [FOUND]    %-16s -> %s\n' "$name" "$(command -v "$name")"
    else
        if [[ "$req" == "required" ]]; then
            printf '  [MISSING]  %-16s (REQUIRED - package: %s)\n' "$name" "$pkg"
            missing_req=$(( missing_req + 1 ))
        else
            printf '  [OPTIONAL] %-16s (optional - package: %s)\n' "$name" "$pkg"
            missing_opt=$(( missing_opt + 1 ))
        fi
    fi
}

echo "Required Linux tools:"
check bash       required "bash"
check jq         required "jq"
check awk        required "gawk"
if command -v awk >/dev/null 2>&1; then
    if awk --version 2>&1 | grep -qi "GNU Awk"; then
        printf '  [OK]       %-16s -> GNU Awk verified\n' "awk-flavor"
    else
        printf '  [MISSING]  %-16s (REQUIRED: awk must be GNU awk (gawk) - run: sudo apt-get install -y gawk)\n' "awk-flavor"
        missing_req=$(( missing_req + 1 ))
    fi
fi
check sed        required "sed"
check grep       required "grep"
check date       required "coreutils"
check flock      required "util-linux"
check sha256sum  required "coreutils"

echo ""
echo "Platform & Phase B/C tools:"
check sqlite3    optional "sqlite3"
check inotifywait optional "inotify-tools"
check auditctl   optional "auditd"
check docker     optional "docker.io"
check shellcheck optional "shellcheck"
check python3    required "python3"

echo ""
echo "Python package dependencies (requirements.txt):"
if command -v python3 >/dev/null 2>&1; then
    for mod_spec in "flask:Flask" "paramiko:paramiko" "bcrypt:bcrypt" "nacl:pynacl"; do
        mod="${mod_spec%%:*}"
        pkg="${mod_spec##*:}"
        if python3 -c "import ${mod}" >/dev/null 2>&1; then
            printf '  [FOUND]    python:%-10s (%s imports OK)\n' "$pkg" "$mod"
        else
            printf '  [MISSING]  python:%-10s (REQUIRED - pip install -r requirements.txt)\n' "$pkg"
            missing_req=$(( missing_req + 1 ))
        fi
    done
fi

echo ""
echo "--------------------------------------------------"
if (( missing_req > 0 )); then
    echo "STATUS: MISSING REQUIRED DEPENDENCIES ($missing_req issue(s); optional missing: $missing_opt)"
    echo ""
    echo "On Ubuntu / Debian, run:"
    echo "  sudo apt-get update && sudo apt-get install -y \\"
    echo "    bash jq gawk util-linux coreutils sqlite3 \\"
    echo "    inotify-tools auditd shellcheck python3"
    echo "  pip install -r ${MIRAGE_HOME}/requirements.txt"
    echo ""
    exit 1
else
    echo "STATUS: All required core dependencies are available (optional missing: $missing_opt)."
    exit 0
fi
