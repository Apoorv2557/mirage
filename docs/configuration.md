# MIRAGE Configuration Reference

MIRAGE adheres to **Hard Rule 5: Config, Not Code**. All parameters, weights, and thresholds reside in `config/*.conf` and are parsed strictly as structured text.

## Configuration Files

| File | Format | Key Function |
| --- | --- | --- |
| `mirage.conf` | `key = value` | Half-life (\(h=60\,\text{s}\)), \(\tau=20\), risk cap (100), cooldown (10 s), decoy limits, paths. |
| `rules.conf` | `type :: pattern :: category :: stage :: w_interest :: w_risk` | Event classification regexes and weights. |
| `policies.conf` | `level :: condition :: threshold :: count :: mode` | Adaptation triggers and decoy generation counts. |
| `decoy_catalog.conf` | `category :: name :: template :: default_dir :: reference` | Repertoire of synthetic decoys and templates. |
| `world.conf` | `key = value` | Synthetic host/organization persona (`.example` domains, RFC 5737 IPs). |
| `mitre.conf` | ` :: ` table | Maps `cmd`, `file`, or `category` onto 8 approximate MITRE ATT&CK triage techniques. |
| `alerts.conf` | `key = value` | Alert thresholds, log file sink (`runtime/alerts.log`), rate limit, and optional OFF-by-default webhook. |
| `gateway.json` | JSON | SSH deception gateway settings, rate limits, and salted demo accounts. |
| `profiles.conf` | `category :: label :: description` | Human-readable mappings for top apparent interests. |
| `monitoring.conf` | `source :: enabled :: command :: description` | Active telemetry sources (`yes`/`no`). |
| `experiments.conf` | `key = value` | Arm definitions, personas, seed counts. |
