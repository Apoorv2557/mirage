# core/

**Purpose:** session lifecycle and the driver that pushes one event through the pipeline.
**Owner:** shared (integration is done jointly) · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `session.sh` | `new`, `end`, `info`, `list`. Creates the session folder and its settings |
| `ingest.sh` | Reads raw events; for each: normalise → store → engine → controller → record result. Holds the per-session lock |
| `replay.sh` | Feeds a recorded event file through `ingest.sh` (used by the demo and by tests) |
| `health.sh` | Checks that required tools and enabled monitors are working |

## Contract
- **ingest in:** raw event JSON lines on stdin + session id.
- **ingest out:** appended lines in the session's logs; decisions printed on stdout.
- A bad event is rejected and logged. It must never stop the loop.

## Rules
- `core/` only orchestrates. It calls other modules; it does not score, generate or validate.
- Process one event completely before the next (lock per session).
