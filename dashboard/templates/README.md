# dashboard/templates/

Jinja2 templates for the MIRAGE dashboard. All pages extend `base.html`; the data each page receives comes from `dashboard/app.py`.

| Template | Routes | What it shows |
|---|---|---|
| `base.html` | all | Sidebar (a menu drawer below 768px), gateway status, auto-refresh, presentation mode, theme switch, keyboard shortcuts. |
| `macros.html` | | Shared pieces: icons, risk meter, help tips, copyable commands, plain-language policy triggers and reasons. |
| `overview.html` | `/`, `/overview` | Highest-risk session trace, headline counts, latest approved response, recent activity, risk and interest distributions. |
| `sessions.html` | `/sessions` | Searchable, filterable, sortable session list; create an empty session. |
| `session.html` | `/session/<id>` | Summary, tripwire trace with replay, tabs for timeline, decisions, decoys, interest and MITRE tags, downloads, end session. |
| `attackers.html` | `/attackers` | Session profiles and remote gateway source IPs. |
| `operate.html` | `/operate` | SSH gateway controls, simulation and experiment forms, background runs, recent remote events. |
| `research.html` | `/research`, `/experiments`, `/experiment/<id>` | Experiment runs, per-arm charts and metrics, hypothesis checks, individual runs, CSV and JSON downloads. |
| `system.html` | `/system` | Tool health, read-only settings, searchable glossary. |
| `errors/` | | 400, 404 and 500 pages. |

## Content rules

- Say "apparent interest", never "intent".
- MITRE tags are an approximate mapping for triage, not attribution.
- Never display passwords or password hashes.
- The dashboard shows scores and decisions made by the engine. It does not compute its own.
- A value the data does not contain is shown as "Not recorded" or "Not measured", never as zero.
