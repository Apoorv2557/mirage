# attacker_sim/

**Purpose:** repeatable, scripted attackers used for demos and experiments.
**Owner:** M3 (backend, dashboard and evaluation) · **Phase:** D

## Put here
| File | Purpose |
| --- | --- |
| `runner.sh` | `runner.sh PERSONA SESSION`: loads a persona and runs it against that session |
| `persona_lib.sh` | Shared helpers: seeded random choices, virtual clock, run-and-report a command, read-and-report a file |
| `personas/credential_hunter.sh` | Searches for passwords, opens credential-like files, reuses tokens it finds |
| `personas/data_thief.sh` | Looks for databases and backups, follows references between files |
| `personas/recon_privilege.sh` | Enumerates users and privileges, then looks for configuration |
| `personas/fingerprinter.sh` | Inspects metadata to decide whether the host is fake |

## Persona contract
A file in `personas/` that defines `persona_run`. It uses the helpers from `persona_lib.sh`.

## Rules
- **No hard-coded target paths.** Find targets with `ls`, `find`, `grep` and follow references.
- **Seeded.** Use the session's seed for every random choice so a run can be replayed exactly.
  Do not call the random generator inside `$(...)`: the state is lost in a subshell.
- **Virtual clock.** Advance a simulated clock for delays so experiments run fast and
  cooldown logic stays meaningful.
- Dangerous-looking steps such as `sudo -l` or login attempts are logged, not executed.
- Run only against a session environment, never against the real system.
