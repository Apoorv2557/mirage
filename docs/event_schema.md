# MIRAGE Event Schema Documentation

## Schema Version 1

Every event passing through the MIRAGE pipeline conforms to `events/event.schema.json`.

### Required Fields
- `schema_version` (integer): Always `1`.
- `event_id` (string): Formatted as `evt-NNNNNN` (e.g. `evt-000042`).
- `seq` (integer): 1-indexed sequence counter within the session.
- `session_id` (string): Formatted as `s-YYYYMMDD-HHMMSS-xxxx`.
- `timestamp` (string): ISO 8601 UTC timestamp (`YYYY-MM-DDTHH:MM:SSZ`).
- `event_type` (string): One of:
  - `session_start`
  - `file_access`
  - `file_create`
  - `file_modify`
  - `file_delete`
  - `command_exec`
  - `decoy_generated`
  - `canary_seen`
  - `session_end`
- `source` (string): Telemetry source (e.g. `shell_rc`, `file_inotify`, `auditd`, `mirage`).

### Optional Fields
- `resource` (string): Target file path.
- `command` (string): Command line string executed.
- `category` (string): Inferred category (`credentials`, `database`, `configuration`, `ssh`, `backups`, `privilege`, `recon`).
- `stage` (string): Inferred attack stage (`recon`, `discovery`, `credential_access`, `database_targeting`, `privilege_enumeration`).
- `rule_code` (string): Identifier of the matching rule from `config/rules.conf`.
- `dir` (string): Working directory context.
- `pid` (integer): Process ID.
- `user` (string): Executing username.
- `decoy_id` (string): Decoy ID if resource was a deployed decoy.
- `canary_id` (string): Canary token (`MIRAGE-...`) if seen in command or file.
- `mitre` (object): Approximate MITRE ATT&CK triage mapping attached by `events/normalize.sh` from `config/mitre.conf` (`{technique_id, technique_name, note: "approximate mapping for triage, not attribution"}`).
- `detail` (object): Arbitrary supplemental metadata (including gateway event labels such as `auth_failure` mapped onto the 9 Schema v1 `event_type` values).
