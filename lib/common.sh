#!/usr/bin/env bash
# lib/common.sh — shared helpers for every MIRAGE module
# Source this file; never execute it directly.
if [[ -n "${_MIRAGE_COMMON_SH_LOADED:-}" ]]; then
    return 0
fi
_MIRAGE_COMMON_SH_LOADED=1
set -euo pipefail

# ---------------------------------------------------------------------------
# Constants & Paths
# ---------------------------------------------------------------------------
readonly MIRAGE_HOME="${MIRAGE_HOME:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
readonly MIRAGE_CONFIG="${MIRAGE_CONFIG:-${MIRAGE_HOME}/config}"
readonly MIRAGE_RUNTIME="${MIRAGE_RUNTIME:-${MIRAGE_HOME}/runtime}"
readonly MIRAGE_LOG_LEVEL="${MIRAGE_LOG_LEVEL:-INFO}"

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
_log_level_num() {
    case "${1:-INFO}" in
        DEBUG) echo 0 ;;
        INFO)  echo 1 ;;
        WARN)  echo 2 ;;
        ERROR) echo 3 ;;
        FATAL) echo 4 ;;
        *)     echo 1 ;;
    esac
}

log() {
    local level="${1:-INFO}"
    shift
    local msg="$*"
    local threshold
    threshold=$(_log_level_num "$MIRAGE_LOG_LEVEL")
    local current
    current=$(_log_level_num "$level")
    if (( current >= threshold )); then
        printf '%s [%-5s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date +%Y-%m-%dT%H:%M:%SZ)" "$level" "$msg" >&2
    fi
}

log_debug() { log DEBUG "$@"; }
log_info()  { log INFO  "$@"; }
log_warn()  { log WARN  "$@"; }
log_error() { log ERROR "$@"; }
log_fatal() { log FATAL "$@"; exit 1; }

# ---------------------------------------------------------------------------
# Time helpers (timestamps come from events, reproducible)
# ---------------------------------------------------------------------------
iso_to_epoch() {
    local ts="${1:?timestamp required}"
    if [[ "$ts" =~ ^[0-9]+$ ]]; then
        echo "$ts"
        return 0
    fi
    if date -u -d "$ts" +%s 2>/dev/null; then
        return 0
    fi
    local clean="${ts%Z}"
    if date -u -d "$clean" +%s 2>/dev/null; then
        return 0
    fi
    log_error "Cannot parse timestamp: $ts"
    return 1
}

epoch_to_iso() {
    local epoch="${1:?epoch required}"
    date -u -d "@${epoch}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || \
    date -u -r "${epoch}" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || {
        log_error "Cannot format epoch: $epoch"
        return 1
    }
}

now_utc() {
    date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date +%Y-%m-%dT%H:%M:%SZ
}

ts_diff() {
    local a b
    a=$(iso_to_epoch "$1")
    b=$(iso_to_epoch "$2")
    echo $(( b - a ))
}

# ---------------------------------------------------------------------------
# Config reading (parsed as data, NEVER sourced or eval'd)
# ---------------------------------------------------------------------------
config_get() {
    local file="${1:?config file required}"
    local key="${2:?key required}"
    local default="${3:-}"

    if [[ ! -f "$file" ]]; then
        if [[ -n "$default" ]]; then
            echo "$default"
            return 0
        fi
        log_error "Config file not found: $file"
        return 1
    fi

    local value
    value=$(grep -E "^[[:space:]]*${key}[[:space:]]*=" "$file" 2>/dev/null \
        | head -n1 \
        | sed 's/^[^=]*=[[:space:]]*//' \
        | sed 's/[[:space:]]*#.*$//' \
        | sed 's/[[:space:]]*$//')

    if [[ -z "$value" ]]; then
        if [[ -n "$default" ]]; then
            echo "$default"
        else
            return 1
        fi
    else
        echo "$value"
    fi
}

config_table_lookup() {
    local file="${1:?file required}"
    local col="${2:?column index required}"
    local value="${3:?value required}"

    [[ -f "$file" ]] || { log_error "Table file not found: $file"; return 1; }

    while IFS= read -r line; do
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        local field
        field=$(echo "$line" | awk -F ' :: ' -v c="$col" '{print $c}' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        if [[ "$field" == "$value" ]]; then
            echo "$line"
        fi
    done < "$file"
}

config_table_read() {
    local file="${1:?file required}"

    [[ -f "$file" ]] || { log_error "Table file not found: $file"; return 1; }

    while IFS= read -r line; do
        [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
        echo "$line"
    done < "$file"
}

table_to_json() {
    local file="${1:?file required}"
    shift
    local cols=("$@")
    [[ -f "$file" ]] || { log_error "Table file not found: $file"; return 1; }

    awk -F ' :: ' -v cols="${cols[*]}" '
    BEGIN {
        n = split(cols, cnames, " ")
        printf "["
        first = 1
    }
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    {
        if (!first) printf ","
        first = 0
        printf "\n  {"
        for (i = 1; i <= n; i++) {
            val = $i
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
            gsub(/\\/, "\\\\", val)
            gsub(/"/, "\\\"", val)
            printf "\"%s\":\"%s\"", cnames[i], val
            if (i < n) printf ", "
        }
        printf "}"
    }
    END {
        if (!first) printf "\n"
        printf "]\n"
    }
    ' "$file"
}

# ---------------------------------------------------------------------------
# Session paths
# ---------------------------------------------------------------------------
session_dir() {
    local session_id="${1:?session_id required}"
    echo "${MIRAGE_RUNTIME}/sessions/${session_id}"
}

session_event_log() {
    local session_id="${1:?session_id required}"
    echo "$(session_dir "$session_id")/events.jsonl"
}

session_decision_log() {
    local session_id="${1:?session_id required}"
    echo "$(session_dir "$session_id")/decisions.jsonl"
}

session_decoy_registry() {
    local session_id="${1:?session_id required}"
    echo "$(session_dir "$session_id")/decoys.tsv"
}

session_state_file() {
    local session_id="${1:?session_id required}"
    echo "$(session_dir "$session_id")/state.json"
}

session_settings_file() {
    local session_id="${1:?session_id required}"
    echo "$(session_dir "$session_id")/settings.json"
}

session_decoy_count() {
    local session_id="${1:?session_id required}"
    local registry
    registry=$(session_decoy_registry "$session_id")
    if [[ -f "$registry" ]]; then
        grep -c '' "$registry" 2>/dev/null || echo 0
    else
        echo 0
    fi
}

# ---------------------------------------------------------------------------
# Locking (flock-based, NO eval)
# ---------------------------------------------------------------------------
session_lock() {
    local session_id="${1:?session_id required}"
    local lock_file
    lock_file="$(session_dir "$session_id")/.lock"
    mkdir -p "$(dirname "$lock_file")"
    exec 200>>"$lock_file"
    flock -x 200
    echo 200
}

session_unlock() {
    local fd="${1:-200}"
    flock -u "$fd" 2>/dev/null || true
    exec 200>&- 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# ID generation
# ---------------------------------------------------------------------------
generate_session_id() {
    local ts
    ts=$(date -u +%Y%m%d-%H%M%S 2>/dev/null || date +%Y%m%d-%H%M%S)
    local rand
    rand=$(printf '%04x' $((RANDOM % 65536)))
    echo "s-${ts}-${rand}"
}

generate_event_id() {
    local seq="${1:?sequence number required}"
    printf 'evt-%06d' "$seq"
}

generate_decoy_id() {
    local seq="${1:?sequence number required}"
    printf 'dcy-%03d' "$seq"
}

# ---------------------------------------------------------------------------
# Environment root
# ---------------------------------------------------------------------------
environment_root() {
    if [[ -n "${MIRAGE_ENV_ROOT:-}" ]]; then
        echo "$MIRAGE_ENV_ROOT"
        return 0
    fi
    local env_root
    env_root=$(config_get "${MIRAGE_CONFIG}/mirage.conf" "environment_root" "runtime/environment")
    if [[ "$env_root" != /* ]]; then
        echo "${MIRAGE_HOME}/${env_root}"
    else
        echo "$env_root"
    fi
}


# ---------------------------------------------------------------------------
# JSON helpers
# ---------------------------------------------------------------------------
json_valid() {
    local str="${1:?json required}"
    if command -v jq >/dev/null 2>&1; then
        jq empty 2>/dev/null <<< "$str"
    else
        python -c "import json, sys; json.loads(sys.stdin.read())" <<< "$str" 2>/dev/null
    fi
}

json_get() {
    local json="${1:?json required}"
    local field="${2:?field required}"
    if command -v jq >/dev/null 2>&1; then
        jq -r ".${field} // empty" <<< "$json"
    else
        python -c "import json, sys; d=json.loads(sys.stdin.read()); v=d.get('$field'); print('' if v is None else v)" <<< "$json" 2>/dev/null
    fi
}
