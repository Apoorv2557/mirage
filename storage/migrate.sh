#!/usr/bin/env bash
# storage/migrate.sh — applies pending database migrations to SQLite
# Usage: migrate.sh [db_file]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

db_file="${1:-${MIRAGE_RUNTIME}/mirage.db}"
mkdir -p "$(dirname "$db_file")"

if ! command -v sqlite3 >/dev/null 2>&1; then
    log_warn "migrate: sqlite3 command not found; skipping migration"
    exit 0
fi

# Ensure migration tracking table exists
sqlite3 "$db_file" << 'EOF'
CREATE TABLE IF NOT EXISTS schema_migrations (
    version VARCHAR(64) PRIMARY KEY,
    applied_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
EOF

mig_dir="${SCRIPT_DIR}/migrations"
for f in "$mig_dir"/*.sql; do
    [[ ! -f "$f" ]] && continue
    mig_name=$(basename "$f")

    # Check if migration has already been applied
    applied=$(sqlite3 "$db_file" "SELECT COUNT(*) FROM schema_migrations WHERE version='$mig_name';" 2>/dev/null || echo 0)
    if [[ "$applied" -eq 0 ]]; then
        log_info "Applying migration: $mig_name"
        sqlite3 "$db_file" < "$f"
        sqlite3 "$db_file" "INSERT INTO schema_migrations (version) VALUES ('$mig_name');"
    fi
done

log_info "Database migrations up to date ($db_file)."
