# MIRAGE: Adaptive Cyber-Deception & Attacker Intelligence Platform

**Version:** 3.0.0  
**Classification:** Adaptive Cyber-Deception & Attacker-Intelligence Platform  
**Authoritative Execution Layer:** Bash/POSIX Pipeline with Optional Local SSH Gateway & Dashboard

---

## 1. Executive Summary

MIRAGE is an internal early-warning tripwire and attacker-intelligence tool for small teams. A decoy host sits on the network; any interaction with it produces a high-confidence alert. While an attacker explores, MIRAGE infers apparent interest via a time-decayed model, places targeted decoys through its Bash pipeline, maps observed activity to MITRE ATT&CK techniques, and produces defender reports and indicators.

Core subsystems:
1. **Bash Deception Pipeline (`events -> engine -> policy -> deception`):** Normalizes telemetry into Schema v1 JSONL, computes exponentially decayed category interest and cumulative risk scores, evaluates policy gates (`L1`–`L3`), and generates validated decoys with unique `MIRAGE-` canary tokens.
2. **Remote Cyber-Deception Gateway (`gateway/`):** A low-interaction Paramiko SSH daemon listening on port 2222 that exposes an in-memory `SyntheticFilesystem` and restricted `SyntheticShell`. It acts purely as a thin sensor/actuator front end wired into `core/session.sh` and `core/ingest.sh`.
3. **Local Web Console (`dashboard/`):** A local-only Flask web interface (`127.0.0.1`) reading session/experiment telemetry and invoking allowlisted Bash scripts under `MIRAGE_HOME`.

```
+-----------------------------------------------------------------------------------------+
|                                    MIRAGE PLATFORM                                      |
+-----------------------------------------------------------------------------------------+
|                                                                                         |
|   +---------------------------------------------------------------------------------+   |
|   |   Remote Gateway (gateway/ :2222)  |  Local Environment & Simulation Telemetry  |   |
|   |   * Paramiko SSH & Salted Hashes   |  * Attacker Personas & Replay Streams      |   |
|   |   * In-Memory SyntheticFilesystem  |  * Isolated Sandbox Directories            |   |
|   +---------------------------------------------------------------------------------+   |
|                                           |                                             |
|                                           v                                             |
|   +---------------------------------------------------------------------------------+   |
|   |             AUTHORITATIVE BASH PIPELINE (core/ -> events/ -> engine/ -> policy) |   |
|   +---------------------------------------------------------------------------------+   |
|   | * Schema v1 Normalization (events/normalize.sh)                                 |   |
|   | * Time-Decayed Interest & Risk Engine (intelligence/engine.sh)                  |   |
|   | * Authoritative Policy Controller & Validator (policy/, deception/validator.sh) |   |
|   +---------------------------------------------------------------------------------+   |
|                                           |                                             |
|                                           v                                             |
|   +---------------------------------------------------------------------------------+   |
|   |                  LOCAL WEB DASHBOARD (dashboard/ 127.0.0.1)                     |   |
|   +---------------------------------------------------------------------------------+   |
|   | * Read-Only Telemetry Views + Localhost-Only Operational Controls               |   |
|   | * REST APIs ({success, data, error, message}) with CSRF Protection              |   |
|   +---------------------------------------------------------------------------------+   |
+-----------------------------------------------------------------------------------------+
```

---

## 2. Remote Cyber-Deception Gateway

### 2.1 Architectural Isolation & Safety
The Remote Deception Gateway (`mirage/gateway/`) provides an interactive deception surface without granting any execution capability or filesystem access on the underlying host operating system:
- **In-Memory Filesystem (`SyntheticFilesystem`):** The virtual directory tree (`/home/admin`, `/Credentials`, `/Database`, `/Backups`, `/Config`, `/Logs`) exists in memory.
- **Path Traversal Containment:** Every path argument is normalized using `posixpath` and anchored to `/`. Relative escape sequences (`../../etc/passwd`, `/etc/shadow`) are trapped and return virtual errors.
- **Simulated Execution Engine (`SyntheticShell`):** Commands are parsed with `shlex` and dispatched to pure Python mock handlers (`whoami`, `id`, `pwd`, `ls`, `cd`, `cat`, `grep`, `find`, `tree`, `uname`, `echo`, `exit`, `sudo -l`, `help`). No host command execution or shell evaluation is performed on user input.

### 2.2 Demonstration Accounts & Rate Limiting
Configured in `mirage/config/gateway.json`:
- Pre-seeded with 4 distinct demonstration roles and salted SHA-256 password hashes (`admin`, `jmartin`, `developer`, `guest`).
- Rate limiting monitors failed attempts per client IP in a rolling time window (default: 5 attempts per 60 seconds), locking out offending IPs for 180 seconds.
- Passwords entered by attackers are never written to disk in plain text; only verification outcomes and sanitized command strings are recorded.

### 2.3 Thin Telemetry Bridge & Bash Pipeline Integration
The gateway never scores events, selects decoy categories, generates tokens, or decides placements itself. All intelligence and deception logic runs inside the single Bash pipeline:
- **Session Initialization:** On client connect, `gateway/events.py` invokes `core/session.sh new adaptive <session_id>`, creating `settings.json`, baseline seed decoys, and `decoys.tsv` with `MIRAGE-` canary tokens, then loads those baseline decoys into `SyntheticFilesystem`.
- **Pipeline Ingestion:** SSH activity (auth attempts, commands, directory/file reads, canary hits) is mapped onto Schema v1 `event_type` values via `config/rules.conf` and forwarded to `core/ingest.sh`, which drives `events/normalize.sh -> intelligence/engine.sh -> policy/controller.sh -> deception/generator.sh`.
- **Actuator Loading:** Whenever `policy/controller.sh` emits a decision creating new decoys (`result.created`), `SyntheticShell` loads those generated files into the active session's virtual filesystem so subsequent attacker `ls`/`find`/`cat` commands see them immediately.
- **No Secret Leakage:** Account verification happens against salted hashes in `config/gateway.json`, and failed login telemetry omits password inputs.

---

## 3. Interactive Local Web Dashboard (7 Pages)

The web console (`dashboard/`) runs Flask + Jinja2 + vanilla JS + vendored Chart.js with a calm dark theme, system font stack, single cyan accent (`#38bdf8`), 8px spacing grid, `(?)` metric tooltips, empty states, and a 5-second auto-refresh toggle:

1. **Overview** (`/` / `/overview`): 4 KPI cards (`Active Sessions`, `Canary Hits`, `Highest Risk Now`, `Decoys Planted`), `"What MIRAGE Just Did"` box, and Live Activity Feed with a `"Run demo"` button when empty.
2. **Sessions** (`/sessions`): Filterable directory (`remote`/`simulation`, threat level, search).
3. **Session Detail** (`/session/<id>`): Plain-English verdict summary, combined timeline, interest bars, `"Why Did MIRAGE Act?"`, decoys table, approximate MITRE ATT&CK tags, and report/IOC downloads.
4. **Attackers** (`/attackers`): Profiles grouped by interest label + behavior heuristic, plus remote source IP summary.
5. **Operate** (`/operate`): Localhost-only SSH gateway start/stop/status with copyable teammate SSH command and simulation launcher (`docs/decisions/0002-dashboard-controls.md`).
6. **Research** (`/research`, `/experiment/<id>`): Study list, per-arm metrics table, Chart.js comparison chart, H1–H3 hypothesis verdicts, and CSV/JSON export.
7. **System & Help** (`/system`): Dependency health, read-only configuration view (no secrets), and plain-language glossary.

### 3.1 REST API Layer
All REST APIs adhere to a unified JSON response schema:
```json
{
  "success": true,
  "data": { ... },
  "message": "Human readable status summary",
  "error": null
}
```
State-modifying endpoints enforce localhost client checks (`127.0.0.1` / `::1`), CSRF token checks in browser sessions, and defense-in-depth HTTP headers (`X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN`, `Content-Security-Policy: default-src 'self' ...` with zero external CDN dependencies).

---

## 4. Verification Summary

| Component | Module | Status |
| :--- | :--- | :--- |
| Low-interaction SSH deception daemon | `gateway/server.py` | Verified on Port 2222 |
| In-memory synthetic filesystem & traversal defense | `gateway/synthetic_fs.py` | Unit Tested |
| Rate limiting & credential hashing | `gateway/server.py` | Tested |
| Bash ingestion & adaptive policy pipeline | `core/`, `intelligence/`, `policy/`, `deception/` | Verified |
| Local Flask dashboard & CSRF API | `dashboard/` | Render & API Tested |
