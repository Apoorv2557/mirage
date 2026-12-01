# lib/

**Purpose:** small helpers every module needs, in one place so nothing is copy-pasted.
**Owner:** shared · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `common.sh` | Logging, time helpers, config reading, table-to-JSON, session paths, locking |
| `safety.sh` (optional split) | `path_inside`, `has_symlink` and other containment checks |

## Rules
- Source it, never execute it (`. "$MIRAGE_HOME/lib/common.sh"`).
- Helpers must be generic. If a function only one module uses, it belongs in that module.
- Everything here must be covered by a test in `tests/unit/`.
- Keep it small. A growing `lib/` is a sign logic is leaking out of its module.

## Do not put here
Event processing, scoring, generation or SQL.
