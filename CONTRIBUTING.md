# Contributing

cradlebox stays small on purpose. Contributions that add new service hooks, fix bugs, or improve docs are very welcome. For larger feature additions, please open an issue first.

## Adding a new service hook

This is the most useful kind of contribution.

1. **Open an issue first** with the service name and how its data lives on disk (single SQLite file? Postgres? Plain files?). This avoids duplicate work and lets us discuss the right approach.
2. Create `hooks.d/<your-service>.sh`. Use one of the helpers (`dump_sqlite`, `dump_postgres`, `dump_mysql`). See `hooks.d/README.md` for the API.
3. Use a `<UPPER>_DB`-style env var so users can override paths without editing the hook (e.g. `VAULTWARDEN_DB`, `NEXTCLOUD_DB_HOST`).
4. Add a row to the table in `README.md` and `hooks.d/README.md`.
5. Test against a real instance of the service.
6. Open a PR.

### Hook code style

- Hooks are sourced into the main script. No shebang. No `set -euo pipefail` (already active in the parent).
- No raw `sqlite3 .backup` / `pg_dump` / `mysqldump` calls. Use the helpers, that's why they exist.
- Sensible defaults that work for the most common deployment (typical Docker compose mount paths).
- Keep it short. The longest existing hook is 35 lines. Yours probably should not exceed that.

## Bug reports

Please include:

- OS and version (the cron and filesystem assumptions are Linux-specific).
- Borg version (`borg --version`).
- The relevant section of `cradlebox.log` if the bug is during a run.
- The contents of `cradlebox.conf` with secrets redacted.

## Code style

- `set -euo pipefail` in any executable script.
- Quote variable expansions: `"${var}"` not `$var`.
- Run `shellcheck` before submitting (CI runs it on PRs once it's set up).
- Keep it boring. cradlebox should be readable by someone who only sometimes writes shell.

## What is out of scope

To keep cradlebox small, the following are intentionally not included:

- A custom restore command. Borg's CLI is fine.
- Multi-repo orchestration. A second `borg create` line is a 1-line change a user can make.
- A subcommand framework (e.g. `cradlebox run`, `cradlebox restore`). The script does one thing.
- Pre-built Docker images. The script runs as a cron entry on the host, not inside a container.
- Per-source granular retention. Borg's prune is per-repo by design.

If you want any of the above, [borgmatic](https://torsion.org/borgmatic/) does most of them well.
