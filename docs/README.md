# docs/

Architecture notes, specifications, guides, and decision records for MIRAGE.

## Contents
- `spec.md` — System specification (architecture, math formulas, 3 experimental arms, metrics, hypotheses)
- `MIRAGE_V3_ARCHITECTURE.md` — Gateway bridge, Bash pipeline, and local dashboard architecture
- `architecture.md` — Data flow between modules
- `configuration.md` — Documentation for all `config/*.conf` and `config/gateway.json` files
- `event_schema.md` — Normalized Schema v1 event format (`events/event.schema.json`)
- `security_model.md` — Trust boundaries and safety invariants (`validator.sh`, `controller.sh`, sandbox)
- `DEMO_SCRIPT.md` — Exact 5-minute single-laptop and two-laptop live demo walkthroughs
- `DEPLOYMENT.md` — Small-team internal tripwire placement and SIEM forwarding guidance
- `LIMITATIONS.md` — Honest technical boundaries and heuristic caveats
- `DASHBOARD_VIVA_GUIDE.md` — 40-question technical viva guide aligned to the implementation
- `testing.md` — Running `tests/run_tests.sh` and `scripts/lint.sh`
- `decisions/` — Architecture Decision Records (`0001`, `0002`)
