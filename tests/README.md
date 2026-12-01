# tests/

**Purpose:** prove each module works alone and together, and that safety limits hold.
**Owner:** everyone writes tests for their own module · **Phase:** every phase

## Put here
| Folder / file | Purpose |
| --- | --- |
| `run_tests.sh` | Runs every `test_*.sh`, prints a summary, exits non-zero on failure |
| `lib/assert.sh` | Tiny assertion helpers so tests need no extra tools |
| `unit/` | One module at a time: normaliser, engine, policy, controller, generator, config parsing |
| `integration/` | Several modules: event pipeline, full feedback loop, personas, experiment runner |
| `safety/` | Path containment, symlinks, decoy limits, cooldown, extension whitelist |
| `fixtures/` | Recorded event files and expected outputs |

## Rules
- A module is not "done" until it has a test.
- Tests use a temporary runtime folder (`MIRAGE_RUNTIME`) and never touch real session data.
- Check numbers against an independent calculation, not against the code's own output.
- The first big test to pass is the end-to-end loop: event in → interest changes → policy
  fires → controller approves → decoy is written inside the root → a later access is recorded.
- Do not start the attacker personas until that test passes reliably.
