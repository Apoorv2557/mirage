# monitoring/

**Purpose:** observe what happens in the environment and report it as raw events. A monitor
reports; it never judges.
**Owner:** M1 (monitoring and environment) · **Phase:** B

## Put here
| File | Purpose |
| --- | --- |
| `monitor.sh` | Starts every source enabled in `config/monitoring.conf` and pipes each into `core/ingest.sh` |
| `sources/file_inotify.sh` | File reads, creates, deletes via `inotifywait` (with burst suppression) |
| `sources/auditd_tail.sh` | File reads with PID and command via auditd rules (needs sudo) |
| `sources/shell_rc.sh` | Logging shell for manual attack sessions: records each command typed |

## Source contract
An executable `sources/<name>.sh` that takes a session id and prints **one raw event as JSON
per line** on stdout. Raw events need only `event_type` and `source`; the normaliser fills
the rest. Add a source by adding a file and one line in `config/monitoring.conf`.

## Rules
- Do not use two sources that report the same action (double counting).
- A recursive `grep` opens every file: keep burst suppression, and let the command event carry it.
- Known limit: commands that bypass the logging shell are not seen. Document it in the report.
- No risk scores, categories or decisions here.
