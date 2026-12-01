# Team conventions

## Branches and commits
- `main` always works. Work on `feature/<module>-<what>` and merge by pull request.
- One module per pull request where possible. Another member reviews.
- Commit messages: `<module>: what changed` (for example `policy: add canary trail rule`).

## Definition of done (per module)
1. It does what its folder README says, using only the documented inputs and outputs.
2. It has tests in `tests/` (unit, plus safety tests if it touches the filesystem).
3. Its settings are in `config/`, not hard-coded.
4. ShellCheck is clean (`scripts/lint.sh`).
5. Its folder README and the relevant doc are updated.

## Contracts are shared
The event, state, request and result formats are used by several people. Change them only by
editing the schema/doc, telling the team, and bumping the version.

## Do not
- Commit `runtime/`, `results/` (except the final run), `*.db`, or any real credential.
- Reach into another module's files. Call its documented entry point.
- Add a dependency without adding it to `scripts/check_dependencies.sh` and the docs.
