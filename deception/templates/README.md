# deception/templates/

One folder per decoy category: `credentials/`, `database/`, `configuration/`, `ssh/`,
`backups/`. Each file is a `.tpl` listed in `config/decoy_catalog.conf`. Use the placeholders
described in `deception/README.md`. Fake data only; never a real format that could be mistaken
for a live secret.
