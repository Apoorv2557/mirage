# intelligence/

**Purpose:** turn a stream of events into an explainable picture: risk, apparent interest,
observed stage, and an attacker profile. It never changes the environment.
**Owner:** M2 (intelligence and deception) · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `engine.sh` | Reads the session's event log, prints the current state JSON (`--trace` = one state per event) |
| `engine.awk` | The maths: decayed per-category score, interest %, additive capped risk, stage list |
| `state.jq` | Builds the state JSON from the engine's output |
| `profile.sh` | End-of-session attacker profile: top interests, stage path, type label, decoys used |

## Contract (state JSON)
`session_id`, `event_count`, `last_event_id`, `last_event_type`, `last_category`, `ts`,
`risk_score`, `risk_level`, `stage`, `stages[]`, `interest{category:%}`, `recent{category:n}`,
`top[]`, `context_dir`.

## Model
```
S_c(t)     = sum_i  w_i * 2^( -(t - t_i) / halflife )
interest_c = 100 * ( 1 - exp( -S_c / tau ) )
risk       = sum of risk weights, capped at 100 (does not decay)
```
Values come from `config/mirage.conf` and `config/rules.conf`.

## Rules
- The engine is a pure function of the event log: same log in, same state out.
- Risk and interest are independent. Say "apparent interest", never "intent".
- Replaceable: any executable with the same contract can be set as `engine_cmd`.
