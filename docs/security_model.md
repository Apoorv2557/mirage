# MIRAGE Security & Containment Model

## 1. Safety Principles

1. **Two Enforcement Points Only (Rule 8)**:
   - `policy/controller.sh`: Enforces session decoy limits (max 40), adaptation burst limits (max 6), minimum cooldown (10 s), arm gating (only `adaptive`), and duplicate trigger suppression.
   - `deception/validator.sh`: Path traversal checks (`..`), strict environment root containment, symlink rejection, extension whitelist, non-overwrite guarantee, and unique token validation.

2. **Network Isolation (Rule 10)**:
   - Experiment and decoy containers execute with `--network none`.
   - Outbound internet access is forbidden.

3. **Synthetic Data Policy (Rule 10)**:
   - All credentials, hostnames, and tokens are artificial.
   - Domain names use the IANA reserved `.example` TLD.
   - IP addresses reside in RFC 5737 documentation blocks (`192.0.2.0/24`).
   - Canary tokens are uniquely prefixed with `MIRAGE-`.

4. **Threat Boundaries**:
   - Decoy files are pure data (`.txt`, `.conf`, `.sql`, `.key`); the platform never executes decoy content.
   - Monitoring sources operate with the least privileges required.
