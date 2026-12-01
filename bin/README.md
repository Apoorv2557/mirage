# bin/

**Purpose:** the one command users type. It only parses the subcommand and calls the right
script. No logic lives here.
**Owner:** shared · **Phase:** A

## Put here
| File | Purpose |
| --- | --- |
| `mirage` | Dispatcher: `session`, `ingest`, `replay`, `run`, `experiment`, `monitor`, `shell`, `state`, `profile`, `dashboard`, `check`, `clean`, `demo` |

## Rules
- Find the project root from the script's own location; never rely on the current directory.
- One line of dispatch per subcommand. If a subcommand needs real code, put it in its module.

## Do not put here
Business logic, configuration, helpers (use `lib/`).
