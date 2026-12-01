# MIRAGE 5-Minute Live Demo Script

This script provides two repeatable 5-minute walkthroughs matching the implemented CLI, Bash pipeline, SSH gateway, and 7-page local web console.

---

## Option A: Single-Laptop Demo (CLI + Local SSH + Dashboard)

### Minute 1 — Health Check & Architecture Overview
Verify dependencies (`bash`, `jq`, GNU `awk` / `gawk`, `sed`, `grep`, `python3` + Flask/Paramiko) and show clean shipping state:
```bash
./bin/mirage check
```
Expected: Checks pass with GNU Awk (`gawk`) and Python modules reported present.

### Minute 2 — End-to-End Replay & Pipeline Evidence
Run the deterministic demo trace (`examples/demo_session.jsonl`) through `events -> engine -> policy -> deception`:
```bash
./bin/mirage demo
```
Find the newly created session ID (`ls -1t runtime/sessions | head -n1`) and inspect its outputs:
```bash
SID=$(ls -1t runtime/sessions | head -n1)
cat "runtime/sessions/${SID}/state.json" | jq '{risk_score, risk_level, top, mitre_techniques, mitre_note}'
cat "runtime/sessions/${SID}/decisions.jsonl" | jq '{level, trigger, category, status, reason}'
cat runtime/alerts.log | tail -n 5
```
Expected: `risk_score` rises, `top[0]` becomes `credentials`, at least one `L1` `approved` decision generates adaptive credential decoys, and `runtime/alerts.log` records `canary_seen` / `first_decoy_touch` alerts without raw secrets.

### Minute 3 — Incident Report, IOCs & Behavior Heuristic
Generate defender triage artifacts directly from Bash:
```bash
./bin/mirage profile "$SID" | jq '.behavior_hint'
./bin/mirage iocs "$SID" --format json | jq '{source_ips, usernames_tried, canary_tokens_touched, decoy_paths_touched}'
./bin/mirage report "$SID" --format md
head -n 25 "runtime/sessions/${SID}/report.md"
```
Expected: Shows `likely interactive` / confidence + exact numbers used, `MIRAGE-` canary tokens touched, IOC summary, and Markdown report with approximate MITRE ATT&CK triage tags.

### Minute 4 — Local SSH Deception Gateway (:2222)
Start the low-interaction SSH deception gateway and connect locally as an attacker:
```bash
./bin/mirage gateway start
./bin/mirage gateway status
ssh -o StrictHostKeyChecking=no -p 2222 admin@127.0.0.1
```
(Use the demo password from `config/gateway.json`.) Inside the synthetic shell:
```bash
whoami
pwd
ls
cat /home/admin/Credentials/credentials.txt
ls /home/admin/Credentials
exit
```
Expected: `cat /home/admin/Credentials/credentials.txt` routes through `core/ingest.sh -> engine -> controller -> generator`. The very next `ls /home/admin/Credentials` reveals newly generated adaptive decoy files (such as `admin_passwords.txt`) inside the synthetic session. Afterwards stop the gateway or keep it running for Minute 5:
```bash
./bin/mirage gateway stop
```

### Minute 5 — 7-Page Local Web Console (`127.0.0.1:5000`)
Start the local web console:
```bash
./bin/mirage dashboard
```
Open `http://127.0.0.1:5000` in a browser and walk through:
1. **Overview**: 4 metric cards with `(?)` tooltips, "What MIRAGE Just Did", and Live Activity Feed.
2. **Sessions** -> click a session -> **Session Detail**: plain-English summary, combined timeline, interest bars, "Why did MIRAGE act?", decoys table, MITRE tags ("approximate mapping for triage, not attribution"), Download Report (`MD`/`HTML`), Export IOCs (`JSON`/`CSV`).
3. **Attackers**: profiles grouped by interest label + remote source IPs.
4. **Operate**: localhost-only gateway start/stop/status (copyable SSH command) and simulation launcher.
5. **Research** & **System & Help**: hypothesis verdicts (`H1`–`H3`) and terminology glossary.

---

## Option B: Two-Laptop LAN Demo (Attacker Laptop + Defender Laptop)

1. **Defender Laptop:**
   ```bash
   ./bin/mirage gateway start
   ./bin/mirage dashboard
   ```
   Open `http://127.0.0.1:5000/operate` and read the exact teammate SSH command displayed on the Operate page (`ssh -p 2222 admin@<DEFENDER_LAN_IP>`). Turn on the `Auto-refresh: ON (5s)` toggle on **Overview**.
2. **Attacker Laptop (on same private LAN):**
   ```bash
   ssh -p 2222 admin@<DEFENDER_LAN_IP>
   ```
   Explore `/home/admin/notes.txt`, `cd /Database`, `ls`, `cat /home/admin/Credentials/aws_keys.env`, `sudo -l`, then attempt `cat ../../etc/passwd` (blocked inside virtual root).
3. **Defender Laptop (within 5 seconds):**
   Watch the new `s-rem-*` session appear under **Sessions**, inspect the live `decisions.jsonl` adaptation in **Session Detail**, view attacker IP & usernames tried under **Attackers**, and export IOCs / incident reports via CLI or UI buttons.
4. **Cleanup after Demo:**
   ```bash
   ./bin/mirage gateway stop
   ```
