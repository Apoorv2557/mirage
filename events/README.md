# events/

**Purpose:** the common language of MIRAGE. Defines what an event is and converts raw
observations into it.
**Owner:** M1 (monitoring and environment) · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `event.schema.json` | The single source of truth: required fields, allowed `event_type` values, schema version |
| `normalize.sh` | One raw event in, one normalised event out. Exit 3 = rejected, 4 = ignored |
| `normalize.jq` | The jq program that does the matching and field building |
| `examples/` | Sample raw and normalised events for tests and docs |

## Normalised event (version 1)
Required: `schema_version`, `event_id`, `seq`, `session_id`, `timestamp`, `event_type`, `source`.
Optional: `resource`, `command`, `category`, `rule_code`, `stage`, `dir`, `pid`, `user`,
`decoy_id`, `canary_id`, `detail`.
Event types: `session_start`, `file_access`, `file_create`, `file_modify`, `file_delete`,
`command_exec`, `decoy_generated`, `canary_seen`, `session_end`.

## Rules
- Adding a field or event type = edit the schema and bump `schema_version` if it breaks readers.
- The normaliser classifies using `config/rules.conf`. No weights or patterns in code.
- Timestamps come from the event, not the wall clock, so replays are reproducible.
- Ignore the project's own writes (generated decoys) so they are not counted as attacker activity.
