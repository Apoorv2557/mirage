# environment/

**Purpose:** build, reset and check the controlled environment the attacker explores.
**Owner:** M1 (monitoring and environment) · **Phase:** B

## Put here
| File | Purpose |
| --- | --- |
| `setup.sh` | Copy the seed tree into a session, register the seed decoys, randomise their metadata; for the `static_full` arm also plant every catalog decoy up to the cap |
| `reset.sh` | Wipe one session's environment and logs (only inside `runtime/sessions/`) |
| `validate.sh` | Check the tree is complete and everything is inside the environment root |
| `templates/` | The seed decoy tree: `Documents`, `Projects`, `Backups`, `Credentials`, `Database`, `SSH` |

## Seed tree (about 12 files, 2 per folder)
Plain fake files that describe the same fake company as `config/world.conf`. At least one
must contain the word "password" so a credential search finds something, and several should
mention other files so an attacker can follow references.

## The three experiment arms
- `static_minimal`: seed tree only, never changes.
- `static_full`: seed tree plus every catalog decoy (up to the cap) planted at the start.
- `adaptive`: seed tree, then MIRAGE adds decoys during the session.

## Rules
- Each session gets its own copy. Never share an environment between sessions.
- Fake data only.
- This folder builds the environment; it never scores or decides anything.
