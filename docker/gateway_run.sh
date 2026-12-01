#!/usr/bin/env bash
# docker/gateway_run.sh — launches the Remote Deception Gateway in a hardened container
# Enforces Section 4 isolation requirements:
# - Non-root execution
# - Read-only root filesystem
# - no-new-privileges
# - Drop all capabilities
# - Memory and CPU limits
# - Only port 2222 published to private LAN / host
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

image_name="mirage-gateway:latest"
container_name="mirage-rdg-service"

# Build image if missing
if ! docker image inspect "$image_name" >/dev/null 2>&1; then
    log_info "Building hardened gateway container image $image_name..."
    docker build -t "$image_name" -f "${SCRIPT_DIR}/Dockerfile.gateway" "${MIRAGE_HOME}"
fi

# Stop existing container if running
if docker ps -a --format '{{.Names}}' | grep -q "^${container_name}$"; then
    log_info "Stopping existing gateway container..."
    docker rm -f "$container_name" >/dev/null 2>&1 || true
fi

# Ensure storage directories exist
mkdir -p "${MIRAGE_HOME}/runtime/gateway" "${MIRAGE_HOME}/runtime/sessions"

log_info "Starting hardened RDG container ($container_name) on port 2222..."

docker run -d \
    --name "$container_name" \
    --restart unless-stopped \
    --read-only \
    --security-opt no-new-privileges:true \
    --cap-drop ALL \
    --pids-limit 100 \
    --memory 512m \
    --cpus 1.0 \
    --tmpfs /tmp:rw,noexec,nosuid,size=64m \
    --volume "${MIRAGE_HOME}/runtime/gateway:/app/runtime/gateway:rw" \
    --volume "${MIRAGE_HOME}/runtime/sessions:/app/runtime/sessions:rw" \
    -p "0.0.0.0:2222:2222" \
    "$image_name"

log_info "Hardened container $container_name is active."
