#!/usr/bin/env bash
# storage/sqlite.sh — persistent storage functions for MIRAGE SQLite database
# Sourced by other modules. Contains the ONLY SQL in the project.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRAGE_HOME="${MIRAGE_HOME:-$(cd "${SCRIPT_DIR}/.." && pwd)}"

# shellcheck source=lib/common.sh
. "${MIRAGE_HOME}/lib/common.sh"

readonly DB_PATH="${MIRAGE_RUNTIME}/mirage.db"

_db_ready() {
    if command -v sqlite3 >/dev/null 2>&1; then
        if [[ ! -f "$DB_PATH" ]]; then
            "${SCRIPT_DIR}/migrate.sh" "$DB_PATH" 2>/dev/null || true
        fi
        return 0
    fi
    return 1
}

# Escape single quotes for SQL
_sql_escape() {
    local val="$1"
    echo "${val//\'/\'\'}"
}

db_event() {
    local event_json="${1:?event_json required}"
    _db_ready || return 0

    local eid seq sid ts etype src cat stg res cmd dir pid usr did cid
    eid=$(json_get "$event_json" "event_id")
    seq=$(json_get "$event_json" "seq")
    sid=$(json_get "$event_json" "session_id")
    ts=$(json_get "$event_json" "timestamp")
    etype=$(json_get "$event_json" "event_type")
    src=$(json_get "$event_json" "source")
    cat=$(json_get "$event_json" "category")
    stg=$(json_get "$event_json" "stage")
    res=$(_sql_escape "$(json_get "$event_json" "resource")")
    cmd=$(_sql_escape "$(json_get "$event_json" "command")")
    dir=$(_sql_escape "$(json_get "$event_json" "dir")")
    pid=$(json_get "$event_json" "pid")
    usr=$(_sql_escape "$(json_get "$event_json" "user")")
    did=$(json_get "$event_json" "decoy_id")
    cid=$(json_get "$event_json" "canary_id")

    [[ -z "$pid" ]] && pid="NULL"

    # Ensure session row exists
    sqlite3 "$DB_PATH" "INSERT OR IGNORE INTO sessions (session_id, created_at) VALUES ('$sid', '$ts');" 2>/dev/null || true

    sqlite3 "$DB_PATH" << EOF 2>/dev/null || true
INSERT OR REPLACE INTO events (
    event_id, seq, session_id, timestamp, event_type, source,
    category, stage, resource, command, dir, pid, user, decoy_id, canary_id
) VALUES (
    '$eid', $seq, '$sid', '$ts', '$etype', '$src',
    '$cat', '$stg', '$res', '$cmd', '$dir', $pid, '$usr', '$did', '$cid'
);
EOF
}

db_snapshot() {
    local state_json="${1:?state_json required}"
    _db_ready || return 0

    local sid ts count risk r_level top_cat int_j rec_j stg_j
    sid=$(json_get "$state_json" "session_id")
    ts=$(json_get "$state_json" "ts")
    count=$(json_get "$state_json" "event_count")
    risk=$(json_get "$state_json" "risk_score")
    r_level=$(json_get "$state_json" "risk_level")
    top_cat=$(jq -r '.top[0] // empty' <<< "$state_json" 2>/dev/null || true)
    int_j=$(_sql_escape "$(jq -c '.interest // {}' <<< "$state_json" 2>/dev/null || echo '{}')")
    rec_j=$(_sql_escape "$(jq -c '.recent // {}' <<< "$state_json" 2>/dev/null || echo '{}')")
    stg_j=$(_sql_escape "$(jq -c '.stages // []' <<< "$state_json" 2>/dev/null || echo '[]')")

    sqlite3 "$DB_PATH" << EOF 2>/dev/null || true
INSERT INTO snapshots (
    session_id, timestamp, event_count, risk_score, risk_level,
    top_category, interest_json, recent_json, stages_json
) VALUES (
    '$sid', '$ts', $count, $risk, '$r_level',
    '$top_cat', '$int_j', '$rec_j', '$stg_j'
);
UPDATE sessions SET risk_score=$risk, primary_interest='$top_cat' WHERE session_id='$sid';
EOF
}

db_decoy() {
    local decoy_id="${1:?decoy_id required}"
    local session_id="${2:?session_id required}"
    local category="${3:?category required}"
    local path="${4:?path required}"
    local token="${5:?token required}"
    local created_at="${6:?created_at required}"
    _db_ready || return 0

    local safe_path
    safe_path=$(_sql_escape "$path")

    sqlite3 "$DB_PATH" << EOF 2>/dev/null || true
INSERT OR REPLACE INTO decoys (
    decoy_id, session_id, category, path, token, created_at, accessed_count
) VALUES (
    '$decoy_id', '$session_id', '$category', '$safe_path', '$token', '$created_at', 0
);
EOF
}

db_decoy_access() {
    local decoy_id="${1:?decoy_id required}"
    _db_ready || return 0

    sqlite3 "$DB_PATH" "UPDATE decoys SET accessed_count = accessed_count + 1 WHERE decoy_id='$decoy_id';" 2>/dev/null || true
}

db_adaptation() {
    local decision_json="${1:?decision_json required}"
    _db_ready || return 0

    local dec_id sid ts lvl cat trig cnt stat reas dest
    dec_id=$(json_get "$decision_json" "decision_id")
    sid=$(json_get "$decision_json" "session_id")
    ts=$(json_get "$decision_json" "event_ts")
    lvl=$(json_get "$decision_json" "level")
    cat=$(json_get "$decision_json" "category")
    trig=$(_sql_escape "$(json_get "$decision_json" "trigger")")
    cnt=$(json_get "$decision_json" "count")
    stat=$(json_get "$decision_json" "status")
    reas=$(_sql_escape "$(json_get "$decision_json" "reason")")
    dest=$(_sql_escape "$(json_get "$decision_json" "destination")")

    [[ -z "$cnt" ]] && cnt=0

    sqlite3 "$DB_PATH" << EOF 2>/dev/null || true
INSERT OR REPLACE INTO adaptations (
    decision_id, session_id, timestamp, level, category,
    trigger, count, status, reason, destination
) VALUES (
    '$dec_id', '$sid', '$ts', '$lvl', '$cat',
    '$trig', $cnt, '$stat', '$reas', '$dest'
);
EOF
}
