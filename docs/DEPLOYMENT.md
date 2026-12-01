# MIRAGE Deployment Guide (Small-Team Internal Trap)

MIRAGE is designed as an **internal early-warning tripwire** and attacker-intelligence collector for small teams on a private network. Any authentication attempt or exploration on the decoy host is treated as a high-confidence triage signal because real staff have no operational reason to touch it.

---

## Recommended Placement

1. **Isolated Internal Network Segment:** Place the host running `bin/mirage gateway start` inside an internal subnet or isolated VLAN (never on the public internet).
2. **Plausible Hostname & Bait:** Give the host a realistic internal name in DNS/inventory (configured conceptually in `config/world.conf` and `config/gateway.json`) that an intruder doing lateral reconnaissance might probe, while keeping legitimate admin workflows pointed elsewhere.
3. **Host Isolation:**
   - Run MIRAGE under a dedicated non-privileged user account (`mirage`, no `sudo` rights).
   - Keep only port `2222` (or DNAT `22 -> 2222` on an isolated VM) reachable from the internal segment.
   - Keep the web dashboard (`dashboard/app.py`) bound strictly to `127.0.0.1` (`http://127.0.0.1:5000`); inspect it over an SSH local port forward (`ssh -L 5000:127.0.0.1:5000 ...`) if administering headless.
4. **Forwarding Telemetry to a SIEM / Log Collector:**
   Ship append-only JSONL streams off-box so an intruder cannot tamper with local logs if the host VM were compromised externally:
   - Session event streams: `runtime/sessions/*/events.jsonl` (Schema v1 JSONL)
   - Security tripwire alerts: `runtime/alerts.log` (JSONL written by `core/notify.sh`)
   - Global gateway audit stream: `runtime/gateway/gateway_events.jsonl`
   Example `rsyslog` / `vector` / `filebeat` approach: point a read-only file forwarder at `runtime/alerts.log` and `runtime/sessions/*/events.jsonl`. Optionally configure `webhook_enabled = true` and an internal `webhook_url` in `config/alerts.conf`.

---

## What NOT To Do

- **NEVER expose MIRAGE (`gateway` port `2222` or `dashboard` port `5000`) directly to the public internet.** It is a research and internal-tripwire tool, not a hardened perimeter honeypot.
- **NEVER place real credentials, real API keys, real database dumps, or production hostnames/IPs inside `config/`, `deception/templates/`, or `gateway/synthetic_fs.py`.** Use RFC 5737 test IP ranges (`192.0.2.0/24`, `198.51.100.0/24`), `.example` domains, and generated `MIRAGE-` tokens only.
- **NEVER run MIRAGE with `root` privileges.**
- **NEVER source `config/*.conf` in shell scripts.** All `.conf` files are parsed strictly as data.
