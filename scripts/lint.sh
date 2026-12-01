#!/usr/bin/env bash
# scripts/lint.sh — runs ShellCheck on every shell script in the project
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

echo "=== Linting MIRAGE shell scripts ==="

has_shellcheck=0
if command -v shellcheck >/dev/null 2>&1; then
    has_shellcheck=1
fi

sh_files=()
while IFS= read -r f; do
    sh_files+=("$f")
done < <(find "${MIRAGE_HOME}" -maxdepth 3 -type f \( -name "*.sh" -o -name "mirage" \) | grep -v "runtime" | sort)

echo "Found ${#sh_files[@]} shell scripts."

syntax_errors=0
for f in "${sh_files[@]}"; do
    if ! bash -n "$f"; then
        echo "  [SYNTAX ERROR] $f"
        syntax_errors=$(( syntax_errors + 1 ))
    else
        echo "  [SYNTAX OK] $f"
    fi
done

if (( has_shellcheck == 1 )); then
    echo "Running ShellCheck..."
    for f in "${sh_files[@]}"; do
        shellcheck -x "$f" || echo "  [SHELLCHECK WARN] $f"
    done
else
    echo "Note: shellcheck not installed on PATH; bash -n syntax checks completed."
fi

if (( syntax_errors == 0 )); then
    echo "All scripts passed syntax validation."
    exit 0
else
    echo "Found $syntax_errors syntax error(s)."
    exit 1
fi
