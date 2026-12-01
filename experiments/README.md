# experiments/

**Purpose:** the evidence. Run identical attackers against three environments and measure.
**Owner:** M3 (backend, dashboard and evaluation) · **Phase:** D

## Put here
| File | Purpose |
| --- | --- |
| `runner.sh` | `--persona P --arms a,b,c --seeds 1-20 --run-id ID`: creates sessions, runs the persona, writes metrics |
| `metrics.sh` | One session in, one CSV row out, computed only from the recorded logs |
| `summarize.sh` | Metrics CSV in, mean and standard deviation per persona and arm |
| `analysis/` | Plot scripts and notebooks for the report graphs |

## Design
Three arms: `static_minimal`, `static_full`, `adaptive`. Four personas. 20 seeds each, so
240 sessions. The same seed is used in every arm. Each session starts from a clean environment.

## Metrics
events · decoy interactions · unique resources · stages reached · decoys exposed · decoys
generated · generated decoys accessed · hit rate · adaptations · prediction accuracy ·
duration · final risk · fingerprinter verdict.

## Rules
- No number goes in the report unless it comes from a logged run.
- Keep the raw logs of the final run in `results/`.
- Report failures too (hypotheses that did not hold, decoys that were detected).
- Definitions of every metric live in `docs/experiment_protocol.md`.
