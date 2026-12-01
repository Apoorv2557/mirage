# MIRAGE Technical Viva Guide (40 Questions & Answers)

All answers below match the current repository code and configuration directly.

---

### Core Architecture & Bash Pipeline

**Q1. What is the purpose of MIRAGE?**  
MIRAGE is an internal early-warning tripwire and attacker-intelligence tool for small teams. A decoy host sits on the private network; any interaction with it is a high-confidence alert, while MIRAGE infers attacker interest, plants targeted decoys, tags approximate MITRE ATT&CK techniques, and exports incident reports and indicators (`IOCs`).

**Q2. What is MIRAGE's novelty claim?**  
To our knowledge, it is one of the few open implementations that drives decoy placement from a time-decayed apparent-interest model and validates it with canary tokens against static baselines.

**Q3. Which component is authoritative in MIRAGE: Bash or Python?**  
The Bash pipeline (`events -> engine -> policy -> deception`) is authoritative. Python is used only in `gateway/` (Paramiko SSH front end) and `dashboard/` (local Flask web console).

**Q4. Trace what happens when one raw event enters `core/ingest.sh`.**  
`core/ingest.sh` acquires a per-session `flock` lock via `session_lock()`, normalizes the raw JSON line through `events/normalize.sh` (`normalize.jq`), appends the normalized Schema v1 event to `events.jsonl`, runs `intelligence/engine.sh` to update `state.json`, runs `policy/controller.sh` to evaluate rules and generate decoys if triggered, and runs `core/notify.sh` to evaluate alert sinks.

**Q5. How does MIRAGE prevent race conditions when concurrent events arrive for the same session?**  
`lib/common.sh` uses `flock -x 200` on `runtime/sessions/<session_id>/.lock` inside `session_lock()` and releases it via `session_unlock()`.

**Q6. Why are `config/*.conf` files never `source`d in Bash?**  
Sourcing executes arbitrary shell syntax. Instead, `lib/common.sh` parses `key = value` files via `config_get` (`grep` + `sed`) and ` :: ` tables via `config_table_read` and `awk`.

**Q7. How does MIRAGE guarantee GNU Awk (`gawk`) availability on Ubuntu/Debian?**  
Both `scripts/check_dependencies.sh` and `core/health.sh` check `awk --version` (or `gawk --version`) for `"GNU Awk"`, because standard Ubuntu ships `mawk`, which lacks features like `mktime()` needed by `intelligence/engine.awk` and `intelligence/behavior_hint.awk`.

**Q8. Why does `bin/mirage` set `set -euo pipefail` across all Bash scripts?**  
`set -euo pipefail` aborts immediately on command errors, unset variable expansions, or pipeline failures so subtle bugs do not silently corrupt session state. All shell scripts are also verified with `bash -n` and `shellcheck` via `scripts/lint.sh`.

---

### Event Normalization & MITRE ATT&CK Mapping

**Q9. What schema do normalized events follow?**  
Every event conforms to `events/event.schema.json` (Schema v1), requiring `schema_version`, `event_id`, `seq`, `session_id`, `timestamp`, `event_type`, and `source`, with `"additionalProperties": false`.

**Q10. What are the 9 allowed `event_type` values in Schema v1?**  
`session_start`, `file_access`, `file_create`, `file_modify`, `file_delete`, `command_exec`, `decoy_generated`, `canary_seen`, and `session_end`.

**Q11. How does `events/normalize.sh` handle loops if MIRAGE itself writes a decoy?**  
If an incoming event has `source == "mirage"` and `event_type == "decoy_generated"`, `normalize.sh` exits with code `4` and `ingest.sh` ignores it cleanly so MIRAGE does not react to its own writes.

**Q12. How does MITRE ATT&CK tagging work in the pipeline?**  
`events/normalize.sh` and `intelligence/mitre_summary.awk` read `config/mitre.conf` (`match_type :: pattern :: technique_id :: technique_name`) and attach matching techniques both to individual events (`.mitre`) and to `state.json` (`.mitre_techniques`).

**Q13. Which 8 MITRE ATT&CK techniques are used, and how are they labeled?**  
Only: `T1083 File and Directory Discovery`, `T1082 System Information Discovery`, `T1033 System Owner/User Discovery`, `T1552.001 Credentials In Files`, `T1548.003 Sudo and Sudo Caching`, `T1110 Brute Force`, `T1078 Valid Accounts`, and `T1005 Data from Local System`. Every UI view and report labels them **"approximate mapping for triage, not attribution"**.

---

### Intelligence Engine & Heuristics

**Q14. What formula computes category apparent interest in `intelligence/engine.awk`?**  
Each rule match in `config/rules.conf` adds weight $w_i$ at timestamp $t_i$ and decays with half-life $h = 60\text{ s}$:
$$S_c(t) = \sum_i w_i \cdot 2^{-(t - t_i)/h}, \qquad I_c(t) = 100 \cdot \left(1 - e^{-S_c(t)/\tau}\right)$$
with $\tau = 20$. Both `halflife` and `tau` are read from `config/mirage.conf`.

**Q15. How does the session risk score differ from apparent interest?**  
Risk score (`risk_score`, capped at `risk_cap = 100`) accumulates additively across matched rules without time decay, and `canary_seen` adds a `+20` bonus. Levels are `low`, `medium` ($\ge 25$), `high` ($\ge 50$), and `critical` ($\ge 75$).

**Q16. Which 7 categories does `intelligence/engine.awk` track?**  
`credentials`, `database`, `configuration`, `ssh`, `backups`, `privilege`, and `recon`.

**Q17. Why does MIRAGE use event timestamps rather than wall-clock `date` inside `engine.awk`?**  
Computing elapsed seconds (`t - t_i`) from event timestamps makes replay (`core/replay.sh`) and simulated experiments deterministic and reproducible regardless of CPU speed.

**Q18. How does `intelligence/profile.sh` distinguish automated vs interactive sessions?**  
`intelligence/behavior_hint.awk` inspects inter-event timing (`timed_intervals`, `median_interval_sec`, `fast_interval_ratio <= 2s`) and command repetition (`repetition_ratio = (total - unique) / total`). Short median intervals or high repetition classify the session as `likely automated`, otherwise `likely interactive`, with `confidence` (`low`/`medium`/`high`) and all numbers reported under `behavior_hint.metrics_used`. It is explicitly documented as a heuristic, not proof.

---

### Policy Controller & Decoy Validation

**Q19. What are the deception levels L0 through L3?**  
`L0` (seed) plants 12 baseline decoys across 6 directories in `core/session.sh`. `config/policies.conf` defines `L1` (`interest_gte >= 40` -> 2 `single` decoys), `L2` (`interest_gte_and_recent >= 70,3,120` -> 4 `cross_reference` decoys), and `L3` (`second_cat_gte_or_canary >= 60` -> 3 `trail` decoys).

**Q20. How does `policy/controller.sh` prevent infinite or runaway decoy generation?**  
It checks `settings.json .arm` (allowing adaptation only under `adaptive` / `ai_adaptive`), verifies `session_decoy_count < max_decoys_per_session` (40), enforces `cooldown` (10 seconds since last approved decision), suppresses duplicate `(trigger, level, category)` combinations already approved, and relies on `deception/validator.sh`.

**Q21. How does `policy/controller.sh` choose where to place new decoys?**  
`policy/controller.sh` never trusts attacker-controlled `cwd` (`context_dir`); it always resolves destinations through `deception/placement.sh <category>` using `config/decoy_catalog.conf` relative to `environment_root`. (Wait: in Phase 1 this fixed a bug where `context_dir=/root` failed validation.)

**Q22. What safety invariants does `deception/validator.sh` enforce?**  
It ensures every target path resolves strictly inside `MIRAGE_ENV_ROOT` (rejecting `..` traversal or system paths), verifies allowed file extensions from `config/mirage.conf`, enforces the session decoy cap, and verifies a valid `MIRAGE-` canary token when required.

**Q23. How are canary tokens generated and detected?**  
`deception/canary.sh generate <session_id>` generates unique `MIRAGE-xxxxxxxx` tokens using `token_prefix` from `config/mirage.conf`. Tokens are stored in `decoys.tsv`, and `events/normalize.sh` flags `canary_seen` if an attacker reads a canary file or passes a `MIRAGE-` token in a command.

**Q24. What happened to `ai_advisor.sh` and `ai_adaptive`?**  
`ai_adaptive` was removed from default experiment arms (`config/experiments.conf`, `experiments/runner.sh`) and dashboard UI to avoid unnecessary complexity and keep the deterministic Bash pipeline central. `ai_advisor.sh` remains in the repository as an optional extension disabled by default (`ai_advisor_enabled = false`).

---

### Alerting, Incident Reports & IOC Exports

**Q25. When does `core/notify.sh` emit alerts?**  
Called from `core/ingest.sh` after the policy step, `core/notify.sh` evaluates `config/alerts.conf` for three triggers: `canary_seen`, `first_decoy_touch` (first access with a `decoy_id`), and `risk_threshold` (`risk_score >= 80` by default).

**Q26. How does `core/notify.sh` avoid alert flooding and secret leaks?**  
It deduplicates each trigger once per session (`.alerted_triggers`), rate-limits bursts per `rate_limit_seconds` (`.last_alert_epoch`), writes to `runtime/alerts.log` without raw canary tokens or passwords, and keeps `webhook_enabled = false` by default (curl 3s timeout when explicitly enabled).

**Q27. What does `bin/mirage report <session_id> [--format md|html]` produce?**  
`core/report.sh` generates `runtime/sessions/<id>/report.md` or safely HTML-escaped `report.html` containing a plain-English verdict paragraph, combined event/adaptation timeline, interest breakdown, risk score, decoys planted vs touched, canary hits, approximate MITRE ATT&CK tags, and IOCs.

**Q28. What does `bin/mirage iocs <session_id> [--format json|csv]` export?**  
`core/iocs.sh` extracts `source_ips`, `usernames_tried`, `canary_tokens_touched`, `commands_run`, and `decoy_paths_touched` in JSON or CSV format, never including plaintext passwords or password hashes.

---

### Remote SSH Gateway (`gateway/`)

**Q29. How does the SSH deception gateway isolate the host OS?**  
`gateway/server.py` uses Paramiko (`ServerInterface`) on port 2222 without invoking host shells or `os.system()`. TCP forwarding, X11 forwarding, agent forwarding, and SFTP are explicitly disabled (`check_channel_*_request` returns `False`), and commands execute solely against the in-memory `SyntheticFilesystem`.

**Q30. How many commands does `SyntheticShell` support?**  
About 14 built-in handlers (`help`, `whoami`, `id`, `pwd`, `ls`, `cd`, `cat`, `find`, `grep`, `tree`, `uname`, `echo`, `sudo`, `exit`/`quit`); unrecognized commands return `bash: <cmd>: command not found`.

**Q31. How is path traversal blocked in `gateway/synthetic_fs.py`?**  
`SyntheticFilesystem.canonicalize()` resolves `~` and relative paths against `cwd`, normalizes `..` via `posixpath.normpath()`, and anchors paths inside the virtual `/`, trapping escapes like `../../etc/passwd`.

**Q32. How does authentication and rate limiting work in `gateway/server.py`?**  
Demo accounts (`admin`, `jmartin`, `developer`, `guest`) in `config/gateway.json` store salted SHA-256 hashes verified with constant-time `hmac.compare_digest()`. `RateLimiter` blocks an IP for 180 seconds after 5 failed attempts in 60 seconds. Passwords are never logged.

**Q33. Does `gateway/` make its own decoy placement or scoring decisions?**  
No. `gateway/events.py` initializes sessions via `core/session.sh new adaptive`, maps SSH events (including `ssh-auth-failed` and `ssh-auth-success` via `config/rules.conf`) onto Schema v1 event types, pipes them into `core/ingest.sh`, and loads any newly created `result.created` decoys back into `SyntheticFilesystem`.

---

### Local Web Dashboard & Comparative Experiments

**Q34. Why was Mode B (`protection/`) removed?**  
MIRAGE focuses strictly on being a deception tripwire and attacker-intelligence tool. Removing the separate inotify host-asset monitor eliminated dual-architecture drift and test/UI bloat.

**Q35. How is the dashboard organized and styled?**  
It has 7 pages (`Overview`, `Sessions`, `Session Detail`, `Attackers`, `Operate`, `Research`, `System & Help`) styled with a calm dark theme, one cyan accent (`#38bdf8`), system fonts only (zero external requests), 8px grid spacing, `(?)` tooltips on metrics, empty states with demo/CLI instructions, and a 5-second auto-refresh toggle.

**Q36. Why are operational controls allowed on the `Operate` page?**  
Per ADR `docs/decisions/0002-dashboard-controls.md`, controls (`Start/Stop Gateway`, `Run demo`, `Launch Simulation`) are localhost-only (`127.0.0.1` / `::1`) conveniences using CSRF validation and allowlisted `shell=False` subprocess calls; they never make adaptation decisions.

**Q37. How does `dashboard/queries.py` guarantee no secrets leak on `/system` or `/api/settings`?**  
`get_settings()` strips `password_hash` and `demo_password` before returning `gateway.json` accounts, and `_parse_kv_conf()` redacts any sensitive key like `webhook_url` or token/secret fields.

**Q38. What are the 3 default experimental arms in `experiments/runner.sh`?**  
`static_minimal` (12 fixed decoys), `static_full` (all 40 catalog decoys pre-planted), and `adaptive` (starts at 12 and generates targeted decoys via `L1`–`L3`).

**Q39. Why do experiments use matched PRNG seeds (`1001`–`1020`) across arms?**  
Each persona uses a deterministic 31-bit LCG PRNG (`attacker_sim/persona_lib.sh`). Sharing identical seeds across all 3 arms guarantees fair comparisons where differences stem from deception strategy rather than RNG variance.

**Q40. What are the main limitations of MIRAGE?**  
Benchmarks use scripted personas rather than live attackers, the fake SSH shell covers ~14 commands, automation classification is a timing/repetition heuristic rather than attribution, and MITRE ATT&CK tagging is an approximate 8-technique triage map (`docs/LIMITATIONS.md`).
