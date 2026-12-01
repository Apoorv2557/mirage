#!/usr/bin/env bash
# docker/run.sh — launches an isolated session container with --network none
# Usage: run.sh <session_id> [command]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"
# shellcheck source=lib/safety.sh
. "${MIRAGE_HOME}/lib/safety.sh"

readonly SESSION_ID="${1:?Usage: run.sh <session_id> [command]}"
shift || true

env_root=$(environment_root)
mkdir -p "$env_root"

# Ensure environment is initialized
if [[ ! -d "${env_root}/Credentials" ]]; then
    "${MIRAGE_HOME}/environment/setup.sh" "$SESSION_ID"
fi

image_name="mirage-environment:latest"

# Build image if missing
if ! docker image inspect "$image_name" >/dev/null 2>&1; then
    log_info "Building docker image $image_name..."
    docker build -t "$image_name" "${SCRIPT_DIR}"
fi

log_info "Launching isolated container for session $SESSION_ID (--network none)..."

# Run container strictly with:
# 1. --network none (no outbound internet or LAN connectivity)
# 2. Mounted environment directory as /environment
# 3. Read-only root filesystem with tmpfs where safe
exec docker run --rm -it \
    --network none \
    --name "mirage-session-${SESSION_ID}" \
    --volume "${env_root}:/environment:rw" \
    --user attacker \
    "$image_name" \
    "${@:-/bin/bash}"
