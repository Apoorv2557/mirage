#!/usr/bin/env bash
# lib/safety.sh — containment and path-safety checks
# Source this file; never execute it directly.
if [[ -n "${_MIRAGE_SAFETY_SH_LOADED:-}" ]]; then
    return 0
fi
_MIRAGE_SAFETY_SH_LOADED=1
set -euo pipefail

# ---------------------------------------------------------------------------
# path_has_dotdot — check if a path contains ".." components
# ---------------------------------------------------------------------------
path_has_dotdot() {
    local path="${1:?path required}"
    if [[ "$path" == *".."* ]]; then
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------------------
# path_inside — check that a target path resides inside a given root directory
# ---------------------------------------------------------------------------
path_inside() {
    local root="${1:?root directory required}"
    local target="${2:?target path required}"

    if path_has_dotdot "$target"; then
        return 1
    fi

    # Strip trailing slashes for clean prefix comparison
    local clean_root="${root%/}"
    local clean_target="${target%/}"

    if [[ "$clean_target" == "$clean_root" || "$clean_target" == "$clean_root"/* ]]; then
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------------------
# has_symlink — check whether any component of a path is a symbolic link
# ---------------------------------------------------------------------------
has_symlink() {
    local target="${1:?path required}"

    local current=""
    local old_ifs="$IFS"
    IFS='/'
    read -ra components <<< "$target"
    IFS="$old_ifs"

    for component in "${components[@]}"; do
        if [[ -z "$component" ]]; then
            current="/"
            continue
        fi
        current="${current%/}/${component}"
        if [[ -L "$current" ]]; then
            return 0
        fi
    done

    return 1
}

# ---------------------------------------------------------------------------
# validate_extension — check if a filename has an allowed extension
# ---------------------------------------------------------------------------
validate_extension() {
    local filename="${1:?filename required}"
    local allowed="${2:?allowed extensions required}"

    local base
    base=$(basename "$filename")
    local ext="${base##*.}"

    # If filename has no dot or starts with dot with no further dot
    if [[ "$ext" == "$base" ]]; then
        return 1
    fi

    local old_ifs="$IFS"
    IFS=','
    read -ra ext_list <<< "$allowed"
    IFS="$old_ifs"

    for allowed_ext in "${ext_list[@]}"; do
        # Trim leading/trailing whitespace
        allowed_ext="${allowed_ext#"${allowed_ext%%[![:space:]]*}"}"
        allowed_ext="${allowed_ext%"${allowed_ext##*[![:space:]]}"}"
        if [[ "$ext" == "$allowed_ext" ]]; then
            return 0
        fi
    done

    return 1
}

# ---------------------------------------------------------------------------
# safe_path_check — combined safety check for a file path
# ---------------------------------------------------------------------------
safe_path_check() {
    local root="${1:?root required}"
    local target="${2:?target required}"
    local allowed_ext="${3:-}"

    if path_has_dotdot "$target"; then
        echo "REJECT: path contains '..': $target" >&2
        return 1
    fi

    if ! path_inside "$root" "$target"; then
        echo "REJECT: path outside environment root: $target" >&2
        return 1
    fi

    if has_symlink "$target"; then
        echo "REJECT: symlink in path: $target" >&2
        return 1
    fi

    if [[ -n "$allowed_ext" ]]; then
        if ! validate_extension "$target" "$allowed_ext"; then
            echo "REJECT: extension not allowed: $target" >&2
            return 1
        fi
    fi

    return 0
}
