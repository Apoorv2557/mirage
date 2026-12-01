# storage/

**Purpose:** persistence. The JSONL logs are the truth; SQLite mirrors them for the dashboard
and for queries. **This is the only folder that contains SQL.**
**Owner:** M3 (backend, dashboard and evaluation) · **Phase:** C

## Put here
| File | Purpose |
| --- | --- |
| `migrations/001_initial.sql` | Tables: sessions, events, snapshots, decoys, adaptations, experiment runs |
| `migrate.sh` | Applies numbered migrations that have not run yet |
| `sqlite.sh` | Functions other modules call: `db_event`, `db_snapshot`, `db_decoy`, `db_decoy_access`, `db_adaptation` |
| `sql.jq` | jq helpers that quote values safely when building SQL |

## Rules
- Other modules call functions here; they never write SQL.
- Never change an applied migration. Add a new numbered file.
- Always quote values (single quotes doubled). No string-built SQL without escaping.
- The database is optional: if it is missing or fails, the core must keep working.
- Never commit `*.db` files.
