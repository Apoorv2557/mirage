# Decision 0001: Declarative Rule-Based Scoring Engine

## Context
MIRAGE requires an explainable and deterministic mechanism to infer apparent attacker interest and calculate system risk from telemetry events.

## Decision
All event patterns, category mappings, and weights are declared in `config/rules.conf`. The mathematical decay is computed in AWK using the exact formula:
$$S_c(t) = \sum_i w_i \cdot 2^{-(t - t_i)/h}, \quad h=60\text{ s}$$
$$I_c(t) = 100 \cdot \left(1 - e^{-S_c(t)/\tau}\right), \quad \tau=20$$

## Rationale
- Completely auditable in an academic viva.
- Tunable without code modifications.
- Decouples scoring logic from observation and enforcement.
