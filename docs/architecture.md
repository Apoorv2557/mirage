# MIRAGE Architecture & Component Contracts

## 1. System Pipeline Overview

MIRAGE operates as a single-direction feedback loop:
```
monitoring/ (real sources)
         \──────── raw events (JSON) ───────
                         │
                  core/  ingest
                         │
                  events/  normalise ──────────────► storage/ (JSONL + SQLite)
                         │
                  intelligence/  risk + apparent interest + stage
                         │  state (JSON)
                  policy/  evaluate ► controller (+ safety gate)
                         │  approved request (JSON)
                  deception/  generate decoys (validated)
                         │
                  environment/  decoy tree  ◄──── attacker acts here
                         │
                         └──── new events ───────────► (loop repeats)
```

## 2. Module Contracts

### events/ (Normalisation)
- **Input**: Raw JSON lines from `monitoring/` or recording.
- **Output**: Normalized event JSON matching `event.schema.json`.
- **Classification**: Matches against `config/rules.conf` (cmd or file pattern).

### intelligence/ (Interest & Risk Engine)
- **Mathematical Formulations**:
  $$S_c(t) = \sum_i w_i \cdot 2^{-(t - t_i)/h}, \quad h=60\text{ s}$$
  $$I_c(t) = 100 \cdot \left(1 - e^{-S_c(t)/\tau}\right), \quad \tau=20$$
  $$\text{Risk}(t) = \min\left(100, \sum_i w_{i,\text{risk}}\right) \quad (\text{no decay})$$
- **State JSON Contract**: `session_id`, `event_count`, `last_event_id`, `last_event_type`, `last_category`, `ts`, `risk_score`, `risk_level`, `stage`, `stages[]`, `interest{}`, `recent{}`, `top[]`, `context_dir`.

### policy/ (Controller & Gatekeeper)
- **Levels**:
  - L1: Any category \(\ge 40\%\) \(\to\) 2 decoys.
  - L2: Category \(\ge 70\%\) AND \(\ge 3\) events in 120 s \(\to\) 4 cross-referenced decoys.
  - L3: Second category \(\ge 60\%\) OR canary seen \(\to\) trail of 3 decoys.
- **Safety**: 10 s cooldown, max 6 per adaptation, max 40 per session, duplicate trigger suppression, `adaptive` arm check.

### deception/ (Synthesis & Validation)
- **Validator**: Root containment, no `..`, no symlinks, extension whitelist, no overwrite, unique canary tokens.
- **Canary Tokens**: Unique `MIRAGE-` prefixed tokens.

### dashboard/ (Read-Only Interface)
- Flask interface reading SQLite (`uri=True`, read-only) or JSONL logs. Never scores, evaluates, or mutates data.
