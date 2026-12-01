# MIRAGE v2 — Interactive Cyber-Deception Dashboard & Secure REST API

MIRAGE v2 provides a unified, web-based cyber-deception operations center and experimentation platform. It combines an authoritative, POSIX-compliant Bash deception engine with an asynchronous, secure Python/Flask orchestration and visualization layer.

---

## Architecture & System Separation

```
+-----------------------------------------------------------------------------------------+
|                                    PRESENTATION LAYER                                    |
|                                                                                         |
|   +---------------------------------------------------------------------------------+   |
|   |                        Flask Web Application (app.py)                           |   |
|   |   - Control Center: Simulation & 4-Arm Experiment Launchers                     |   |
|   |   - Intelligence Center: Monitored Sessions, Threat Telemetry & Risk Gauges     |   |
|   |   - Session Detail: Timeline, Decoy Inventory (Seed vs Adaptive), Apparent Interest |
|   |   - Research Center: 4-Arm Matrix Study Analysis, Metrics & CSV/JSON Exports    |   |
|   |   - Platform Health: Dependency Checks, Filesystem Roots & Runtime Health       |   |
|   +---------------------------------------------------------------------------------+   |
|                                            |                                            |
|                                            v                                            |
|   +---------------------------------------------------------------------------------+   |
|   |                         Secure REST API & Job Manager                           |   |
|   |   - Standardized Envelope: {"success": bool, "data": ..., "error": ...}         |   |
|   |   - Subprocess Execution: Popen(cmd, shell=False) with 120s/300s Timeouts       |   |
|   |   - Security Controls: Regex ID Whitelist, Canonical Path Traversal Defense     |   |
|   +---------------------------------------------------------------------------------+   |
+--------------------------------------------|--------------------------------------------+
                                             |  Spawns background processes /
                                             |  Reads JSONL & state files (Read-Only)
                                             v
+-----------------------------------------------------------------------------------------+
|                                    AUTHORITATIVE CORE                                   |
|                                                                                         |
|   +-------------------+  +-------------------+  +-------------------+  +------------+   |
|   | core/session.sh   |  | policy/controller |  | deception/gen     |  | experiments|   |
|   | Ingest & Monotonic|  | Risk Scoring &    |  | Dynamic Decoys &  |  | 4-Arm Multi|   |
|   | Virtual Clock     |  | Safety Limits     |  | Canary Tokens     |  | Arm Runner |   |
|   +-------------------+  +-------------------+  +-------------------+  +------------+   |
|                                            |                                            |
|                                            v                                            |
|                  $MIRAGE_HOME/runtime/ & $MIRAGE_HOME/results/                          |
|         (events.jsonl, state.json, decoys.tsv, decisions.jsonl, summary.json)           |
+-----------------------------------------------------------------------------------------+
```

### Core Separation Guarantees:
1. **Bash Authoritative Core:** All cyber-deception logic, risk scoring, category apparent interest decay, decoy path generation, Canary token generation, and experimental execution are implemented exclusively in native Bash scripts.
2. **Read-Only Telemetry Presentation:** Python and Flask never generate decoys, modify security state, or calculate risk scores. The dashboard queries on-disk artifacts (`events.jsonl`, `state.json`, `decoys.tsv`, `summary.json`).
3. **Fault Isolation:** A crash or restart of the web server has zero impact on active honeypot monitoring or background experimental runs.

---

## Quick Start & Execution

### 1. Launch the Web Interface
From the repository root:
```bash
./bin/mirage dashboard
```
Or directly using Python:
```bash
export PATH="$HOME/.local/bin:$PATH"
cd mirage/dashboard
python3 app.py
```
By default, the server binds to `http://127.0.0.1:5890`.
You can customize the host and port via environment variables:
```bash
MIRAGE_HOST="0.0.0.0" MIRAGE_PORT=8080 python3 app.py
```

---

## Web Views & Functional Capabilities

| View | Route | Description |
| :--- | :--- | :--- |
| **Control Center** | `/control` or `/` | Interactive simulation launcher (5 personas), 4-arm experiment runner, active session management, and live asynchronous job polling. |
| **Intelligence Center** | `/intelligence` | Monitored session overview, threat risk level distribution, active asset category radar, and instant telemetry inspector. |
| **Session Detail** | `/session/<session_id>` | Deep telemetry viewer with category filters, dynamic event timeline, apparent interest spectrum (Chart.js), deployed decoy inventory (Seed baseline vs. Adaptive placement with adversary interaction tracking), and AI recommendation attribution. |
| **Research Center** | `/research` | Overview of multi-arm experimental studies, cross-arm metrics comparison, and access to individual study analyses. |
| **Experiment Detail** | `/experiment/<exp_id>` | Scientific comparative evaluation across the four arms (`static_minimal`, `static_full`, `adaptive`, `ai_adaptive`), interaction intensity vs. engagement rate charts, attribution integrity caveats, and one-click CSV / JSON download buttons. |
| **System Health** | `/health` | Live platform health diagnostic checking core dependencies (`python3`, `bash`, `inotifywait`, `auditctl`, `docker`, `shellcheck`) and runtime filesystem storage roots. |

---

## REST API Reference

All API responses follow a uniform, predictable JSON schema:
```json
{
  "success": true,
  "data": { ... },
  "message": "Human-readable description.",
  "error": null
}
```

### Endpoints

| Method | Endpoint | Description | Status Codes |
| :--- | :--- | :--- | :--- |
| `GET` | `/api/health` | Platform diagnostic health status, tool dependencies, and storage roots. | `200` |
| `GET` | `/api/sessions` | List all sessions with summarized telemetry, risk scores, and active status. | `200` |
| `POST` | `/api/session/new` | Create and initialize a new isolated session via `core/session.sh new`. | `201`, `400` |
| `POST` | `/api/session/<id>/end` | Gracefully terminate an active session via `core/session.sh end`. | `200`, `400`, `404` |
| `GET` | `/api/session/<id>` | Full telemetry, apparent interest, and adversary profiling for a session. | `200`, `400`, `404` |
| `GET` | `/api/session/<id>/events` | Paginated and category-filtered event timeline (`?limit=50&offset=0&category=credentials`). | `200`, `400`, `404` |
| `GET` | `/api/session/<id>/decisions`| Policy decisions, AI advisor recommendations, and fallback attribution records. | `200`, `400`, `404` |
| `GET` | `/api/session/<id>/decoys` | Decoy inventory distinguishing Seed Baseline from Adaptive Placement and tracking touch counts. | `200`, `400`, `404` |
| `POST` | `/api/simulate` | Asynchronously launch a synthetic attacker simulation (`attacker_sim/runner.sh`). | `201`, `400`, `409` |
| `POST` | `/api/experiment` | Asynchronously launch a 4-arm experimental matrix (`experiments/runner.sh`). | `201`, `400`, `409` |
| `GET` | `/api/experiments` | List all completed experimental studies with metadata and run counts. | `200` |
| `GET` | `/api/experiment/<id>` | Comprehensive study analysis with cross-arm aggregated means. | `200`, `400`, `404` |
| `GET` | `/api/experiment/<id>/summary` | Aggregated cross-arm evaluation metrics (`summary.json`). | `200`, `400`, `404` |
| `GET` | `/api/experiment/<id>/export/csv` | Download full experimental run matrix as RFC 4180 CSV (`summary.csv`). | `200`, `400`, `404` |
| `GET` | `/api/experiment/<id>/export/json`| Download complete aggregated experimental report as JSON (`summary.json`). | `200`, `400`, `404` |
| `GET` | `/api/jobs` | List recent background simulation and experiment jobs. | `200` |
| `GET` | `/api/jobs/<job_id>` | Poll status (`queued`, `running`, `completed`, `failed`), return code, and recent logs. | `200`, `404` |

---

## Security Architecture & Defenses

1. **Subprocess Execution Safety:**
   Background jobs are executed via `subprocess.Popen(cmd_list, shell=False)`. System arguments are passed as discrete vector elements directly to the kernel `execve` call, completely eliminating shell command injection vulnerabilities.
2. **Identifier Whitelisting:**
   All identifiers (`session_id`, `exp_id`, `job_id`) are validated against `^[a-zA-Z0-9_\-\.]+$`. Metacharacters, spaces, backticks, pipes, and control characters are rejected immediately with HTTP 400.
3. **Canonical Path Containment:**
   All file accesses and exports verify canonical path containment using `os.path.commonpath([resolved_target, allowed_root]) == allowed_root`, preventing path traversal (`../`) attacks.
4. **Defense-in-Depth HTTP Headers:**
   Every response includes `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN`, and strict `Content-Security-Policy`.
5. **Memory and Process Bounds:**
   In-memory process logs are ring-buffered to the most recent 50–100 lines to prevent memory exhaustion, while complete execution streams are preserved in `runtime/jobs/<job_id>.log`.

---

## Verification & Testing

MIRAGE features an extensive automated test suite covering all modules:

```bash
# Run all 16 test suites (unit, safety, AI advisor, metrics, personas, E2E)
bash tests/run_tests.sh

# Run dashboard-specific unit and REST API tests
bash tests/unit/test_dashboard_foundation.sh

# Run end-to-end integration and security validation tests
bash tests/integration/test_dashboard_e2e.sh

# Run ShellCheck and syntax validation across all shell scripts
bash scripts/lint.sh
```
