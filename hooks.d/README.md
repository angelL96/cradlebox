# Hooks

Hooks are small bash files that run before `borg create` to prepare data that can't be safely captured as a plain file copy. The main use case is database dumps: copying a live SQLite/MySQL/Postgres file while the owning process is mid-write can produce a corrupt snapshot. Hooks dump a consistent copy first.

## Enabling a hook

In `cradlebox.conf`:

```bash
ENABLED_HOOKS=(vaultwarden paperless-ngx)
```

Each entry is the name of a file in this directory: `hooks.d/<name>.sh`.

## Available hooks

| Hook | What it does | Main override |
|---|---|---|
| `vaultwarden` | SQLite online backup of Vaultwarden's `db.sqlite3` | `VAULTWARDEN_DB` |
| `nginx-proxy-manager` | SQLite online backup of NPM's `database.sqlite` | `NPM_DB` |
| `paperless-ngx` | SQLite or Postgres dump | `PAPERLESS_DB_BACKEND` |
| `nextcloud` | MySQL or Postgres dump | `NEXTCLOUD_DB_BACKEND` |
| `home-assistant` | Noop, HA's own backup automation handles this | (none) |
| `adguard-home` | Noop, AdGuard's `stats.db` is not real SQLite | (none) |

## Overriding hook paths

Hooks ship with defaults that assume a typical Docker compose layout: each service has its own subdirectory under `${SOURCES[0]}` (e.g. `${SOURCES[0]}/vaultwarden/db.sqlite3`). If your install differs, set the override variable in `cradlebox.conf`. The whole config file is sourced before any hook runs, so the variables are visible to the hooks.

```bash
# cradlebox.conf
ENABLED_HOOKS=(vaultwarden nextcloud)

VAULTWARDEN_DB="/srv/vw/data/db.sqlite3"

NEXTCLOUD_DB_BACKEND="postgres"
NEXTCLOUD_DB_USER="ncuser"
NEXTCLOUD_DB_NAME="nextcloud"
PGHOST="db.internal"
```

See the main `README.md` ("Configuring hook paths and credentials") for the full per-hook list of defaults and override variables, including Postgres and MySQL credentials for `paperless-ngx` and `nextcloud`.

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
2. Use an UPPERCASE env var (convention: `<SERVICE>_DB` for SQLite, `<SERVICE>_DB_*` for Postgres/MySQL connection details) so users can override paths and credentials from `cradlebox.conf`. Default it to `${SOURCES[0]}/<your-service>/...` for the Docker-compose case.
3. Call one of the helpers (`dump_sqlite`, `dump_postgres`, `dump_mysql`).
4. Add a row to the "Available hooks" table above, including the main override variable.
5. Open a PR. See `CONTRIBUTING.md`.

Skeleton:

```bash
# <service-name> pre-hook.
# Override path with <SERVICE>_DB env var.

MYSERVICE_DB="${MYSERVICE_DB:-${SOURCES[0]}/myservice/db.sqlite3}"
dump_sqlite "${MYSERVICE_DB}" "myservice.db"
```

Hooks are sourced into the main script with `set -euo pipefail` already active. Any failure aborts the run before `borg create` starts. That's intentional, you don't want a "successful" archive missing your password DB.
