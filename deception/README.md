# deception/

**Purpose:** create the synthetic decoys the controller has approved, safely.
**Owner:** M2 (intelligence and deception) · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `generator.sh` | Approved request in, result out. Picks catalog entries, renders templates, writes files, registers them |
| `placement.sh` | Chooses the destination directory; falls back to the category default |
| `validator.sh` | The last gate before a file is written (see below) |
| `canary.sh` | Creates unique fake tokens and checks they are not already used |
| `metadata.sh` | Randomises modification time and permissions so decoys do not look copied |
| `templates/<category>/*.tpl` | Decoy file templates (`credentials`, `database`, `configuration`, `ssh`, `backups`) |

## Template placeholders
`{{TOKEN}}` `{{HOST}}` `{{DOMAIN}}` `{{USER}}` `{{PROJECT}}` `{{COMPANY}}` `{{REF}}`.
Values come from `config/world.conf`, so every decoy describes the same fake company.

## Contract
- **in:** request `{request_id, session_id, category, destination, count, mode, event_ts}`.
- **out:** result `{status, created[], failures[]}`; each created item has path, category,
  decoy id and token.
- Every created decoy is appended to the session's `decoys.tsv` registry.

## Validator checks (all must pass)
destination inside the environment root · no `..` · no symlink in the path · extension allowed ·
file does not already exist · session decoy budget not exceeded · token unique.

## Rules
- Decoys are data. Nothing in this project ever executes decoy content.
- All values are fake. Tokens start with the configured prefix (`MIRAGE-`).
- The generator never decides *when* to adapt; it only does what an approved request says.
