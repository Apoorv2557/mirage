# MIRAGE — Adaptive Cyber-Deception & Attacker Intelligence Platform

MIRAGE is an internal early-warning tripwire and attacker-intelligence tool for small teams. A decoy host sits on the network; any interaction with it produces a high-confidence alert (real staff have no operational reason to touch it). While an attacker explores, MIRAGE infers apparent interest via a time-decayed model, plants targeted decoys, tags observed actions with approximate MITRE ATT&CK techniques, and exports incident reports and indicators for defenders.

To our knowledge, MIRAGE is one of the few open implementations that drives decoy placement from a time-decayed apparent-interest model and validates it with canary tokens against static baselines.

---

## 1. Quick Start

### Install & Dependency Check
Ensure GNU Awk (`gawk`), `jq`, `bash`, and Python dependencies (`Flask`, `paramiko`, `bcrypt`, `pynacl`) are installed:
```bash
pip install -r requirements.txt
./bin/mirage check
```

### Run the Built-In Replay Demo
Replay `examples/demo_session.jsonl` through the Bash pipeline (`events -> engine -> policy -> deception -> notify`):
```bash
./bin/mirage demo
SID=$(ls -1t runtime/sessions | head -n1)
./bin/mirage state "$SID" | jq .
./bin/mirage profile "$SID" | jq .
./bin/mirage report "$SID" --format md
./bin/mirage iocs "$SID" --format json
```

### Start the Local Web Dashboard (`127.0.0.1:5000`)
```bash
./bin/mirage dashboard
```
Open `http://127.0.0.1:5000` in your browser for the 7-page local console (`Overview`, `Sessions`, `Session Detail`, `Attackers`, `Operate`, `Research`, `System & Help`). Operational controls on `Operate` are localhost-only conveniences; the Bash pipeline remains authoritative.

### Start the Remote SSH Deception Gateway (`:2222`)
```bash
./bin/mirage gateway start
./bin/mirage gateway status
ssh -p 2222 admin@127.0.0.1
# Check gateway events, then stop when done:
./bin/mirage gateway logs
./bin/mirage gateway stop
```
Demo account credentials stay strictly inside `config/gateway.json`. The SSH gateway runs an in-memory `SyntheticFilesystem` and `SyntheticShell` (~14 built-in commands) wired directly into `core/session.sh` and `core/ingest.sh` — zero real host command execution.

### Run Simulations & Multi-Arm Experiments
```bash
# Single deterministic attacker simulation
./attacker_sim/runner.sh credential_hunter

# Comparative 3-arm experiment (static_minimal, static_full, adaptive)
./experiments/runner.sh --arms static_minimal,static_full,adaptive
```

---

## 2. Core Architecture

```
SSH Gateway (gateway/ :2222)  |  Local CLI / Replay / Attacker Sim
                              v
          events/normalize.sh (Schema v1 + config/mitre.conf)
                              v
          intelligence/engine.sh (gawk decay h=60s, tau=20, risk<=100)
                              v
          policy/controller.sh (L1-L3 gates, cooldown, session cap)
                              v
          deception/generator.sh + validator.sh (MIRAGE- canaries)
                              v
          core/notify.sh (runtime/alerts.log, dedupe & rate-limit)
```

Every adaptation decision flows through a single pipeline (`events -> engine -> policy -> deception`), while local dashboard controls on `127.0.0.1` act strictly as convenience triggers for CLI entrypoints without making scoring or placement decisions (`docs/decisions/0002-dashboard-controls.md`).

---

## 3. Running Tests & Linting

```bash
bash scripts/lint.sh
bash tests/run_tests.sh
python3 -m unittest tests/integration/test_v3_e2e.py
```

Clean ephemeral runtime artifacts when finished:
```bash
./bin/mirage clean --force
```

---

## 4. Documentation Index

- `docs/spec.md` — Platform specification, scoring math, arms, personas, and hypotheses
- `docs/MIRAGE_V3_ARCHITECTURE.md` — Gateway-to-pipeline bridge and local dashboard architecture
- `docs/DEMO_SCRIPT.md` — 5-minute single-laptop and two-laptop LAN demo scripts
- `docs/DEPLOYMENT.md` — Small-team internal tripwire placement and log forwarding
- `docs/LIMITATIONS.md` — Honest technical limits, simulated constraints, and heuristic notes
- `docs/DASHBOARD_VIVA_GUIDE.md` — 40-question technical viva guide
