# Hooks

Hooks are small bash files that run before `borg create` to prepare data that can't be safely captured as a plain file copy. The main use case is database dumps: copying a live SQLite/MySQL/Postgres file while the owning process is mid-write can produce a corrupt snapshot. Hooks dump a consistent copy first.

## Enabling a hook

In `cradlebox.conf`:

```bash
ENABLED_HOOKS=(vaultwarden paperless-ngx)
```

Each entry is the name of a file in this directory: `hooks.d/<name>.sh`.

## Available hooks

| Hook | What it does |
|---|---|
| `vaultwarden` | SQLite online backup of Vaultwarden's `db.sqlite3` |
| `nginx-proxy-manager` | SQLite online backup of NPM's `database.sqlite` |
| `paperless-ngx` | SQLite or Postgres dump (set `PAPERLESS_DB_BACKEND`) |
| `nextcloud` | MySQL or Postgres dump (set `NEXTCLOUD_DB_BACKEND`) |
| `home-assistant` | Noop. Documents that HA's own backup automation handles this. |
| `adguard-home` | Noop. Documents that AdGuard's `stats.db` is not real SQLite. |

## Helpers available inside a hook

The main script defines these before sourcing any hook, so you can call them directly:

### `dump_sqlite <src_path> <out_name>`
Consistent SQLite snapshot via the online backup API. The source is opened read-only (`file:...?mode=ro`), so it can't conflict with the live process.

### `dump_postgres <out_name> [pg_dump args...]`
Wraps `pg_dump --no-owner --clean --if-exists`. Pass connection args (`-h`, `-U`, `-d`) or rely on `PG*` env vars / `~/.pgpass`.

### `dump_mysql <out_name> [mysqldump args...]`
Wraps `mysqldump --single-transaction --quick`. Pass connection args (`--host`, `--user`) or use `~/.my.cnf` for credentials. **Don't pass `--password=` on the command line**, it's visible in `ps`.

## Variables available inside a hook

- `${SOURCES[@]}`: configured backup sources
- `${DUMPS_DIR}`: write your dumps here, the main script picks them up
- `${SCRIPT_DIR}`: the cradlebox install dir (rarely needed)

## Writing your own hook

1. Create `hooks.d/<your-service>.sh`.
2. Use a `<UPPER>_DB`-style env var to let users override the source path.
3. Call one of the helpers.
4. Add a row to the table above.
5. Open a PR. See `CONTRIBUTING.md`.

Skeleton:

```bash
# <service-name> pre-hook.
# Override path with <SERVICE>_DB env var.

MYSERVICE_DB="${MYSERVICE_DB:-${SOURCES[0]}/myservice/db.sqlite3}"
dump_sqlite "${MYSERVICE_DB}" "myservice.db"
```

Hooks are sourced into the main script with `set -euo pipefail` already active. Any failure aborts the run before `borg create` starts. That's intentional, you don't want a "successful" archive missing your password DB.
