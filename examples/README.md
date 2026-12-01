# examples/

**Purpose:** small, safe sample data for demos and documentation.
**Owner:** shared · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `demo_session.jsonl` | A scripted attacker session as raw events (recon → credential search → credential file → decoy → canary → `sudo -l`). `mirage demo` replays it |
| `sample_output/` | Saved state, decisions and profile from a demo run, for the report |

## Rules
- Fake data only. Use `@@TOKEN:<relative path>@@` in a command to mean "the canary token of
  that decoy"; replay swaps in the real value.
- Keep files small and readable.
