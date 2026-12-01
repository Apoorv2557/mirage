#!/usr/bin/env bash
# scripts/clean.sh — safely cleans generated runtime and results directories
# Usage: clean.sh [--force]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

FORCE=0
if [[ "${1:-}" == "--force" || "${1:-}" == "-f" ]]; then
    FORCE=1
fi

runtime_dir="${MIRAGE_HOME}/runtime"
results_dir="${MIRAGE_HOME}/results"

# Safety verification: ensure paths are strictly inside MIRAGE_HOME
if ! path_inside "${MIRAGE_HOME}" "${runtime_dir}" || ! path_inside "${MIRAGE_HOME}" "${results_dir}"; then
    log_fatal "Safety violation: paths outside MIRAGE_HOME"
fi

if (( FORCE == 0 )); then
    printf 'This will remove generated session data in %s and %s.\nAre you sure? [y/N] ' "$runtime_dir" "$results_dir"
    read -r resp
    if [[ "$resp" != "y" && "$resp" != "Y" ]]; then
        echo "Aborted."
        exit 0
    fi
fi

# Clean runtime/ and results/ (preserving .gitkeep, README.md, and results/final/), plus __pycache__
find "${runtime_dir}" -mindepth 1 -not -name ".gitkeep" -not -name "README.md" -delete 2>/dev/null || true
find "${results_dir}" -mindepth 1 -not -path "${results_dir}/final" -not -path "${results_dir}/final/*" -not -name ".gitkeep" -not -name "README.md" -delete 2>/dev/null || true
find "${MIRAGE_HOME}" -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true

mkdir -p "${runtime_dir}/sessions" "${runtime_dir}/environment" 2>/dev/null || true

echo "MIRAGE runtime, temporary results, and Python caches cleaned."
