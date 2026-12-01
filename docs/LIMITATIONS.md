# MIRAGE Honest Limitations

This document states the exact boundaries and known limitations of the current implementation.

1. **Simulated Attackers:** The 4 benchmark personas (`credential_hunter`, `data_thief`, `recon_privilege`, `fingerprinter`) and `custom_attacker` are deterministic Bash scripts driven by a 31-bit LCG PRNG. They do not represent all tactics of real human operators.
2. **Low-Interaction Fake Shell (~14 Commands):** The SSH gateway (`gateway/shell.py`) implements ~14 built-in commands (`help`, `whoami`, `id`, `pwd`, `ls`, `cd`, `cat`, `find`, `grep`, `tree`, `uname`, `echo`, `sudo`, `exit`/`quit`) over an in-memory `SyntheticFilesystem`. Real ELF binaries, compilers, outbound connections, SFTP, and port forwarding are not supported or executed.
3. **Lab-Scale Evaluation:** Experiment runs use controlled virtual-clock delays (`delay = 5s` by default, `steps = 20`) inside local sandbox directories. Results measure relative differences between the three arms (`static_minimal`, `static_full`, `adaptive`) under those controlled conditions.
4. **Heuristics Are Not Proof:**
   - The `likely automated` vs `likely interactive` label in `intelligence/profile.sh` is a simple threshold heuristic over inter-event timing intervals and exact command repetition. Slow scripts or fast copy-pasting humans can cross thresholds.
   - Apparent-interest scoring (`halflife = 60s`, `tau = 20`) prioritizes recent rule matches and is sensitive to rule weights in `config/rules.conf`.
5. **MITRE ATT&CK Mapping Is Approximate:** `config/mitre.conf` maps observed commands, paths, and categories onto 8 common techniques (`T1083`, `T1082`, `T1033`, `T1552.001`, `T1548.003`, `T1110`, `T1078`, `T1005`) as an approximate triage aid, not threat-actor attribution.
6. **Optional Extensions Disabled by Default:** `intelligence/ai_advisor.sh` and webhook notifications (`config/alerts.conf`) are OFF by default so runtime behavior has zero external network dependencies.
7. **Alert Deduplication Scope:** `core/notify.sh` deduplicates per `(session_id, trigger)` and rate-limits using wall-clock seconds, so high-speed synthetic replays with `rate_limit_seconds > 0` may suppress secondary triggers that occur within the same window.
