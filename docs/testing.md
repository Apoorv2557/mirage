# MIRAGE Testing Guide

## Running Tests

### Automated Suite
Run the full test suite via:
```bash
bash tests/run_tests.sh
```

### Dependency Verification
Check tool availability and package requirements:
```bash
bash scripts/check_dependencies.sh
```

### Script Linting
Run ShellCheck and syntax validation across all shell scripts:
```bash
bash scripts/lint.sh
```

### Test Hierarchy
1. `tests/unit/`:
   - `test_common.sh`: Time parsing, config reading, locking, paths.
   - `test_safety.sh`: Path traversal, containment, symlink checks.
   - `test_events.sh`: Event schema normalisation and pattern matching.
   - `test_engine.sh`: Decayed interest and additive risk mathematical fidelity.
   - `test_policy.sh`: Policy threshold evaluation (L1, L2, L3).
   - `test_generator.sh`: Decoy generation and template substitution.
2. `tests/safety/`:
   - `test_safety_limits.sh`: Cooldown, duplicate trigger suppression, decoy budget.
3. `tests/integration/`:
   - `test_loop.sh`: Closed-loop end-to-end replay, determinism, canary token detection.
