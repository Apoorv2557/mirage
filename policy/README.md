# policy/

**Purpose:** decide whether the environment should change, and enforce the safety limits.
**Owner:** M2 (intelligence and deception) · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `evaluate.sh` / `evaluate.jq` | State in, list of satisfied rules out (what *should* happen) |
| `controller.sh` | Takes the best satisfied rule and decides if it is *allowed*: arm, duplicate, cooldown, budget. Builds the adaptation request, calls the generator, records the decision |

## Contract
- **evaluate in:** state JSON. **out:** array of `{level, category, count, mode, trigger}`.
- **controller in:** state JSON. **out:** decision JSON lines (also appended to `decisions.jsonl`).
- Decision fields: `decision_id`, `request_id`, `trigger`, `level`, `category`, `destination`,
  `count`, `status`, `reason`, `event_id`, state summary, `result`.

## Safety limits (all enforced here)
- cooldown between adaptations (measured in event time),
- decoys per adaptation and per session,
- no repeat of the same trigger for the same category,
- adaptation only for the `adaptive` arm.

## Rules
- Policy decides what; the controller decides whether. Generation code does not live here.
- Every approved decision must be traceable: triggering event, state at decision time, rule.
