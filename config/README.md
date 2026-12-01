# config/

**Purpose:** everything that can be tuned without touching code.
**Owner:** M2 (intelligence and deception) · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `mirage.conf` | General settings: paths, half-life, risk thresholds, safety limits, pluggable commands |
| `rules.conf` | Event classification rules: pattern, category, stage, interest weight, risk weight |
| `policies.conf` | Adaptation rules: level, condition, threshold, count, mode |
| `decoy_catalog.conf` | Decoys MIRAGE may generate: category, name, template, default directory, reference |
| `world.conf` | The one fake company (hosts, users, projects, domain) all decoys draw from |
| `profiles.conf` | Label for the top interest category in the attacker profile |
| `monitoring.conf` | Which monitoring sources are on |
| `experiments.conf` | Arms, personas, seeds, runs per persona |

## Formats
- Settings: `key = value`, `#` for comments.
- Tables: columns separated by ` :: ` (space-colon-colon-space); the header comment in each
  file lists the columns.
- **Parsed as data, never sourced or evaluated.** A config file must not be able to run code.

## Rules
- Every new tunable value goes here, not into a script.
- Rule order in `rules.conf` matters (first match wins). Say so in a comment when it does.
- Fake data only. Use reserved domains such as `.example`.
