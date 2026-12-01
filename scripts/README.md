# scripts/

**Purpose:** developer helpers that are not part of the running system.
**Owner:** shared · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `check_dependencies.sh` | Lists required tools (bash, jq, awk, sqlite3, flock, sha256sum) and optional ones (inotifywait, auditctl, docker, shellcheck, python3/Flask) |
| `lint.sh` | Runs ShellCheck on every shell script |
| `clean.sh` | Removes generated data under `runtime/` and `results/` (asks first) |

## Rules
- Scripts here must be safe to run twice.
- `clean.sh` only deletes inside this project's `runtime/` and `results/`.
