# MIRAGE — Project Specification

## Purpose and Story
MIRAGE is an internal early-warning tripwire and attacker-intelligence tool for small teams (Linux & Shell Programming course project). A decoy host sits on the private network; because real users have no operational reason to touch it, any interaction is a high-confidence alert. While an attacker explores, MIRAGE infers what they seem to be after (apparent interest), plants more decoys of that kind through its Bash pipeline, tags observed behavior with approximate MITRE ATT&CK techniques, and exports reports and indicators (`IOCs`) defenders can act on.

**Novelty claim:** To our knowledge, MIRAGE is one of the few open implementations that drives decoy placement from a time-decayed apparent-interest model and validates it with canary tokens against static baselines.

---

## Architecture
The platform is built around one authoritative Bash/POSIX pipeline with optional Python front/viewer modules (`gateway/` and `dashboard/`):

1. **`events/normalize.sh` + `normalize.jq`**: Normalizes raw telemetry into `events/event.schema.json` (Schema v1: `session_start`, `file_access`, `file_create`, `file_modify`, `file_delete`, `command_exec`, `decoy_generated`, `canary_seen`, `session_end`), matches `config/rules.conf`, detects `decoys.tsv` / `MIRAGE-` canary hits, and attaches approximate MITRE ATT&CK triage tags from `config/mitre.conf`.
2. **`intelligence/engine.sh` + `engine.awk`**: Evaluates exponentially decayed interest across 7 categories (`credentials`, `database`, `configuration`, `ssh`, `backups`, `privilege`, `recon`) and cumulative risk (0–100), attaching aggregated `mitre_techniques` to `state.json`.
3. **`intelligence/profile.sh` + `behavior_hint.awk`**: Generates `profile.json` from `config/profiles.conf` plus a documented timing/repetition heuristic (`likely automated` vs `likely interactive`, confidence `low`/`medium`/`high`, and exact numbers used).
4. **`policy/controller.sh` + `evaluate.jq`**: Evaluates `config/policies.conf` (`L1`–`L3`), enforces `cooldown` (10s), duplicate trigger suppression, and `max_decoys_per_session` (40), resolves placement via `deception/placement.sh` (never attacker `cwd`), and calls `deception/generator.sh` + `deception/validator.sh`.
5. **`core/notify.sh`**: Reads `config/alerts.conf` (log sink `runtime/alerts.log` ON by default, webhook OFF by default) and emits deduplicated, rate-limited JSONL alerts on `canary_seen`, `first_decoy_touch`, and `risk_threshold` (default 80) without secrets.
6. **`core/report.sh` & `core/iocs.sh`**: CLI/API exports via `bin/mirage report <id> [--format md|html]` and `bin/mirage iocs <id> [--format json|csv]` (never leaking plaintext passwords).
7. **`gateway/` (Port 2222 SSH Front End)**: Thin Paramiko server with salted SHA-256 demo accounts (`config/gateway.json`), in-memory `SyntheticFilesystem`, and restricted `SyntheticShell`. Forwards all telemetry via `core/session.sh new adaptive` and `core/ingest.sh`, and loads `result.created` decoys back into memory without duplicating scoring, canary generation, or placement rules.
8. **`dashboard/` (`127.0.0.1:5000`)**: 7-page Flask + Jinja2 + vanilla JS + vendored Chart.js local console (`Overview`, `Sessions`, `Session Detail`, `Attackers`, `Operate`, `Research`, `System & Help`) using system fonts only and zero external network calls. Localhost-only controls invoke CLI scripts safely (`docs/decisions/0002-dashboard-controls.md`).

### Removed / Disabled Scope
- **Mode B Real-System Asset Protection (`protection/`)** was removed to eliminate dual-architecture drift and focus MIRAGE strictly on its core deception-tripwire mission.
- **`ai_adaptive` from default experiment arms**: Removed from default evaluation arms in `config/experiments.conf` and `experiments/runner.sh` and omitted from the dashboard; `intelligence/ai_advisor.sh` remains an optional extension disabled by default (`ai_advisor_enabled = false`).

---

## How the Engine Decides
Every category $c$ accumulates an exponentially decayed weight using half-life $h = 60\text{ s}$ from event timestamps:
$$S_c(t) = \sum_{i} w_i \cdot 2^{-(t - t_i)/h}$$
Apparent interest saturates smoothly into $[0, 100]$ with constant $\tau = 20$:
$$I_c(t) = 100 \cdot \left(1 - e^{-S_c(t)/\tau}\right)$$
Risk score is additive over matched rules (plus $+20$ on `canary_seen`), capped at `risk_cap = 100`.

### Deception Levels (`config/policies.conf`)
- **Level 0 (Seed):** 12 baseline decoys across 6 directories (`core/session.sh`).
- **Level 1 (`L1`):** Any category interest $\ge 40\%$ -> places `2` single-category decoys.
- **Level 2 (`L2`):** Interest $\ge 70\%$ and $\ge 3$ events in category within $120\text{ s}$ -> places `4` cross-referenced decoys.
- **Level 3 (`L3`):** Secondary category interest $\ge 60\%$ OR `canary_seen` -> places `3` connected trail decoys.

---

## Experiment Design (`config/experiments.conf`)
- **3 Default Arms:**
  1. `static_minimal`: 12 baseline seed decoys only, no adaptation.
  2. `static_full`: All catalog decoys pre-planted (40 decoys), no adaptation.
  3. `adaptive`: 12 baseline seed decoys + live Bash pipeline adaptation (`L1`–`L3`).
- **4 Attacker Personas:** `credential_hunter`, `data_thief`, `recon_privilege`, `fingerprinter` (plus optional `custom_attacker`).
- **Hypotheses:**
  - `H1`: `adaptive` reaches more unique resources and stages than `static_minimal`.
  - `H2`: `adaptive` achieves comparable telemetry engagement to `static_full` while exposing fewer decoys on disk.
  - `H3`: `adaptive` next-category prediction accuracy beats random chance (`> 1/N`).
