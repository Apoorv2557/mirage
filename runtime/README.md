# runtime/

Ephemeral session logs, state snapshots, alert logs, gateway logs, and synthetic decoy sandbox directories created while MIRAGE runs.

## Layout
- `sessions/<session_id>/` — Created per session (`events.jsonl`, `state.json`, `decisions.jsonl`, `decoys.tsv`, `settings.json`, `profile.json`, optional `report.md`/`.html`)
- `environment/` — Default local decoy root (RFC 5737 / fake files only)
- `gateway/` — Gateway PID file, `gateway.log`, `gateway_events.jsonl`, and SSH host key
- `alerts.log` — Append-only JSONL security alerts written by `core/notify.sh`

## Cleanup
Run `./bin/mirage clean --force` (or `bash scripts/clean.sh --force`) to wipe ephemeral `runtime/` contents while keeping `.gitkeep` and this `README.md`.
