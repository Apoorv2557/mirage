# MIRAGE v1 build prompt (paste into Antigravity / any coding agent)

Open the `mirage/` folder as the workspace, put the MIRAGE v2 spec in `docs/spec.md`, then paste everything inside the box below as the first message. Use the follow-up prompts at the end for each later step.

---

```
ROLE
You are a build assistant for MIRAGE, a Linux & Shell Programming course project. The architecture is already designed and fixed. You are NOT the architect. Your only job is to fill in the existing folder structure with code that follows the plan exactly.

SOURCES OF TRUTH (read ALL of these before writing anything, then reply with a 10-line summary of your understanding and wait for my "go")
1. README.md (flow diagram, folder map, 9 rules, "Where do I put...?" table, naming conventions)
2. The README.md inside every folder (purpose, owner, files, formats, rules, what NOT to put there)
3. docs/spec.md (the MIRAGE v2 specification: interest formula, deception levels, event flow, safety)
If two sources disagree, STOP and ask me. Do not choose yourself.

GOAL: MIRAGE v1 = phases A + B + C
A  Walking skeleton on recorded events: bin, config, lib, core, events, intelligence, policy, deception, scripts, examples
B  Real environment and monitoring: environment, docker, monitoring
C  Storage and dashboard: storage (SQLite mirror of the JSONL), dashboard (read-only Flask)
NOT in v1 (do not create, stub or "prepare" them): attacker_sim, experiments, any LLM/AI feature, any extension from phase E.

THE LOOP (must work end to end)
observe -> analyze -> infer apparent interest -> adapt (generate decoys) -> observe again.
Say "apparent interest", never "intent".

HARD RULES (a violation means the work is wrong, even if it runs)
1. Create files ONLY at the paths listed in the folder READMEs. If you think a file or folder is missing, ask me. Do not add one.
2. Do not add features, options, flags, endpoints, tables, dependencies, or "nice to haves" that are not in the spec. No refactors, renames, or reorganisation of the structure.
3. Language: Bash first (awk, jq, grep, sed, find, inotifywait, flock). Python/Flask ONLY inside dashboard/. No other languages, no extra pip/npm packages beyond Flask. Ask before using any tool not listed in docs.
4. One-way data flow. Modules talk only through JSON lines (event, state, request, result). No module sources or reads another module's internals.
5. Config, not code. Every weight, threshold, rule, decoy and limit lives in config/*.conf. Config files are parsed as data (` :: ` tables, `key = value`), NEVER sourced or eval'd.
6. Formulas exactly as in the spec: S_c(t)=sum w*2^(-(t-t_i)/h), h=60 s; interest=100*(1-e^(-S/tau)), tau=20; risk additive, capped at 100, no decay. Time comes from event timestamps, never the wall clock.
7. Deception levels exactly as in the spec: L1 any category >=40% -> 2 decoys; L2 >=70% and >=3 events in 120 s -> 4 decoys; L3 second category >=60% or canary seen -> trail of 3. Cooldown 10 s, max 6 decoys per adaptation, max 40 per session. These numbers live in config, not in code.
8. Safety lives ONLY in policy/controller.sh (limits, cooldown) and deception/validator.sh (path containment, extensions, no overwrite). Never bypass them, never duplicate them elsewhere.
9. SQL only in storage/. JSONL is the source of truth; SQLite is a rebuildable mirror. The dashboard only READS, and never decides, scores, or generates.
10. Fake data only: `.example` domains, `MIRAGE-` tokens, no real credentials, no real paths hard-coded, no network from the decoy container (`--network none`).
11. Every .sh file: executable, `#!/usr/bin/env bash`, `set -euo pipefail`, snake_case name, quoted variables, no `eval`, no `rm -rf` on a variable path. Must pass `shellcheck`.
12. Do not edit any README to match your code. If code and README disagree, the README wins, so fix the code.
13. Do not run anything outside this workspace. No sudo, no installs, no auto-approved shell commands: show me each command that installs or deletes anything first.

HOW YOU WORK (strict gates)
- Build ONE phase at a time, ONE folder at a time, in this order: A: lib -> config -> events -> intelligence -> policy -> deception -> core -> bin -> scripts -> examples. Then B, then C.
- For each folder, before coding, list the exact files you will create (names from the README) and wait for my "ok".
- After each folder: write its tests in tests/ (unit/integration/safety, fixtures in tests/fixtures/), run them with shellcheck, show me the output, then STOP and wait.
- A phase is done only when its gate passes:
  Gate A: `bin/mirage replay examples/<sample>.jsonl` runs the full loop on recorded events; the same input gives the same output twice (determinism); safety tests pass.
  Gate B: a session runs inside Docker with the network off; inotify events flow into the pipeline and produce decoys in the environment.
  Gate C: `bin/mirage` can rebuild SQLite from the JSONL; the dashboard shows sessions, timeline, interest per category, risk, decoys, adaptation log, all from storage only.
- Do not start the next phase until I say "phase X approved".
- Keep each reply short: files created, tests run, results, open questions. No long explanations of what you did.

WHEN UNSURE
Ask me one specific question and stop. Never guess, never fill a gap with your own design, never write a TODO and carry on. If you finish a task and think "this would be better if...", write it as a one-line suggestion at the end of your reply and DO NOT implement it.

FIRST ACTION NOW
Read everything listed under SOURCES OF TRUTH, reply with your 10-line summary plus any contradictions or missing details you found, and wait for "go". Write no code yet.
```

---

## Follow-up prompts (use these after the first reply)

**Start a phase / folder**
```
go. Start Phase A, folder lib/. List the exact files from lib/README.md and wait for ok.
```

**After it lists files**
```
ok. Create exactly those files and their tests. Then run shellcheck and the tests, show the output, and stop.
```

**Phase gate**
```
Run the Gate A checks from the build prompt, including running the replay twice and diffing the outputs. Show the raw output. Do not claim a pass without it.
```

**Drift check (run at the end of every phase)**
```
Audit what you built against the 13 hard rules. List every file you created that is not named in a folder README, every dependency you added, every number hard-coded in a script that should be in config/, and any place that bypasses the controller or validator. Do not fix anything yet, only report.
```

**If it drifts**
```
Stop. You added <thing> which is not in the plan. Revert it, keep only what the folder README lists, and re-run the tests.
```

**Phase B / C**
```
Phase A approved. Read the READMEs for environment/, docker/ and monitoring/ again, then list the files you will create for Phase B, folder by folder, and wait for ok.
```
```
Phase B approved. Same procedure for storage/ then dashboard/ (Phase C). The dashboard must be read-only and use only the storage functions.
```
