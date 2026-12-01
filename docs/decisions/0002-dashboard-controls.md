# Decision 0002: Localhost-Only Operational Controls in the Web Dashboard

## Context
MIRAGE's core deception pipeline (`events -> engine -> policy -> deception`) runs in Bash and is controllable from the CLI (`bin/mirage`). Operators and reviewers also use the Flask web console (`dashboard/`) to observe sessions, start/stop the local SSH gateway, run the replay demo, or launch synthetic simulations during demonstrations.

## Decision
1. **Localhost Binding & Request Guard:** The dashboard binds to `127.0.0.1` by default, and all mutating endpoints (`/api/gateway/*`, `/api/simulate`, `/api/demo`, `/api/experiment`, `/api/session/*`) enforce localhost origin checks (`127.0.0.1` / `::1`) plus CSRF token validation in browser sessions.
2. **Allowlisted Invocation Only:** Controls invoke fixed Bash entrypoints (`gateway/manage.sh`, `core/replay.sh`, `attacker_sim/runner.sh`, `experiments/runner.sh`, `core/session.sh`) via `subprocess.run(..., shell=False)` with regex-validated identifiers (`^[a-zA-Z0-9_.-]+$`).
3. **Zero Adaptation Logic in the Dashboard:** The dashboard never scores events, generates canary tokens, evaluates L1–L3 rules, or chooses decoy paths. All adaptation decisions stay inside `intelligence/`, `policy/controller.sh`, and `deception/`.

## Rationale
- Prevents untrusted network clients from controlling local background processes.
- Keeps the single Bash pipeline authoritative across CLI, SSH gateway, and web views.
- Keeps all operational shortcuts reversible and auditable.
