# docker/

**Purpose:** isolation. The decoy environment and the attacker scripts run in a container that
cannot reach the internet.
**Owner:** M1 (monitoring and environment) · **Phase:** B

## Put here
| File | Purpose |
| --- | --- |
| `Dockerfile` | Small base image with only the tools the environment needs; non-root user |
| `run.sh` | Starts the container: `--network none`, the session's environment mounted as a volume |
| `README.md` | Notes on how auditd on the host watches the mounted path |

## Rules
- `--network none` unless a documented experiment needs more.
- Run as a non-root user inside the container.
- auditd runs on the host kernel, so mount the decoy directory as a volume and watch that
  path from the host.
- Never mount anything from the real home directory.
