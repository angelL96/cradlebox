# cradlebox

Encrypted, versioned, deduplicated backups for your self-hosted apps. Daily, automatic, in 5 commands.

A thin [BorgBackup](https://www.borgbackup.org/) wrapper with batteries-included pre-hooks for the apps you actually run: Vaultwarden, Nginx Proxy Manager, Paperless-ngx, Nextcloud, Home Assistant, AdGuard Home. Designed to be hackable: it's a single bash script you can read in 10 minutes.

## Why

If you self-host on a NAS or homelab, your services keep state on disk that you'd cry to lose. Vaultwarden's `db.sqlite3`. Paperless's documents. Your Nextcloud data dir. Home Assistant configs. Plain `rsync` is not enough: copy a live SQLite file mid-write and you can get a silently corrupt snapshot. Most cloud backup tools either don't handle this, or charge you to.

cradlebox:

- Uses BorgBackup for encrypted, versioned, deduplicated archives.
- Runs SQLite / Postgres / MySQL online dumps before each archive (consistent, no service downtime).
- Lives as a git repo with a versioned `/etc/cron.d/` entry: migrating between machines is `git clone && ./install-cron.sh`.
- Is around 200 lines of bash you can fork and modify.

## Requirements

cradlebox is a bash script that shells out to Borg and (optionally) database CLI tools. Install only the ones you actually need.

| Tool | When you need it | Install (Debian / Ubuntu / UGOS) |
|---|---|---|
| `borg` (BorgBackup) | Always | `sudo apt install borgbackup` |
| `curl` | If you enable Telegram notifications | `sudo apt install curl` |
| `sqlite3` | If you enable any SQLite hook (vaultwarden, nginx-proxy-manager, paperless on SQLite) | `sudo apt install sqlite3` |
| `pg_dump` | If you enable a Postgres hook (paperless on Postgres, nextcloud on Postgres) | `sudo apt install postgresql-client` |
| `mysqldump` | If you enable a MySQL or MariaDB hook (Nextcloud, etc.) | `sudo apt install default-mysql-client` |
| `cron` | Only for `install-cron.sh`. Already on most distros. | `sudo apt install cron` |

Other distros: package names differ but the binaries are the same. On Alpine: `apk add borgbackup sqlite postgresql-client mariadb-client`. On RHEL / Fedora: `dnf install borgbackup sqlite postgresql mariadb`.

If your distro's `borg` package is too old (some LTS releases ship 1.1.x), drop the [static binary](https://github.com/borgbackup/borg/releases) into `/usr/local/bin/borg` and `chmod +x`.

bash 4.4 or newer is required (the script uses array features and `${var+set}` syntax). Any Linux from the last 8 years is fine; macOS bash 3.2 is not supported.

## Quickstart

Tested on Debian / Ubuntu / UGOS (UGREEN NAS). Other Linux distros should work; macOS BSD-cron differs and is not officially supported.

```sh
# 1. Clone where it will live (e.g. /home/<you>/services/cradlebox)
git clone https://github.com/angelL96/cradlebox.git
cd cradlebox

# 2. Generate cradlebox.conf. Edit SOURCES and BORG_REPO_PATH to match your
#    setup, and ENABLED_HOOKS for the apps you run (see "Supported services").
cat > cradlebox.conf <<'EOF'
SOURCES=("/mnt/data")
BORG_REPO_PATH="/mnt/raid1/backups/cradlebox"
DUMPS_DIR="${SOURCES[0]}/_cradlebox_dumps"
ENABLED_HOOKS=(vaultwarden)

ARCHIVE_PREFIX="cradlebox"
COMPRESSION="zstd,3"
KEEP_DAILY=7
KEEP_WEEKLY=4
KEEP_MONTHLY=6
COMPACT_DAY=7
EOF

# 3. Generate passphrase.env with a random 32-byte passphrase.
#    CRITICAL: copy the printed value to your password manager AND an offline
#    location (paper, second device). See FAQ for why.
cat > passphrase.env <<EOF
export BORG_PASSPHRASE='$(openssl rand -base64 32)'
EOF
chmod 600 passphrase.env
cat passphrase.env                                # save this OUT of the file

# Optional: copy the borg exclude template if you want to exclude paths
cp exclude.list.example exclude.list

# 4. Initialize the Borg repo (one time only)
source passphrase.env
source cradlebox.conf
sudo BORG_PASSPHRASE="${BORG_PASSPHRASE}" borg init \
    --encryption=repokey-blake2 "${BORG_REPO_PATH}"

# Save the key file too (alongside the passphrase) to your offline location.
sudo borg key export "${BORG_REPO_PATH}" /tmp/borg.key
# ... save /tmp/borg.key offline, then:
shred -u /tmp/borg.key

# 5. First manual run
sudo ./cradlebox.sh

# 6. Schedule (default: daily at 03:30)
sudo ./install-cron.sh
# or override: sudo SCHEDULE='0 4 * * *' ./install-cron.sh
```

## Configure `cradlebox.conf` and `passphrase.env`

The Quickstart pastes a working `cradlebox.conf` and auto-generates `passphrase.env`. This section explains what each variable does, in case you want to deviate from the defaults.

### Variables in `cradlebox.conf`

- **`SOURCES`** (array): directories Borg will archive. One or more.
- **`BORG_REPO_PATH`**: where the encrypted backup lives. Use a separate physical disk from `SOURCES`. A backup on the same disk is not a backup.
- **`DUMPS_DIR`**: temp dir for DB dumps from pre-hooks. Must live inside one of `SOURCES` so the dumps end up inside the archive. Wiped automatically after each run.
- **`ENABLED_HOOKS`** (array): pre-hooks to run before each backup. Each name matches a file in `hooks.d/<name>.sh`.
- **`ARCHIVE_PREFIX`**: archive name prefix. Each archive is `<prefix>-YYYY-MM-DDThh:mm`.
- **`COMPRESSION`**: passed to `borg create --compression`. Default `zstd,3` is the sweet spot for speed and ratio.
- **`KEEP_DAILY` / `KEEP_WEEKLY` / `KEEP_MONTHLY`**: retention windows for `borg prune`. Defaults 7 / 4 / 6.
- **`COMPACT_DAY`**: day-of-week to run `borg compact` (1=Mon ... 7=Sun, 0 disables). Compaction is slow, so it is not done daily.
- **`TELEGRAM_ENABLED`**: set to `"true"` to enable Telegram notifications.
- **`TELEGRAM_BOT_TOKEN`**: Bot token from `@BotFather`.
- **`TELEGRAM_CHAT_ID`**: chat id to receive notifications.
- **`TELEGRAM_NOTIFY_ON_START`** / **`TELEGRAM_NOTIFY_ON_SUCCESS`** / **`TELEGRAM_NOTIFY_ON_FAILURE`**: per-event toggles.
- **`TELEGRAM_OUTPUT_MODE`**: `summary`, `tail`, or `document`.
- **`TELEGRAM_TAIL_LINES`**: number of lines sent when output mode is `tail`.
- **`TELEGRAM_MESSAGE_PREFIX`**: string prepended to all Telegram messages.

Common shapes for `SOURCES`:

- **Docker compose on a NAS** (each service is a dir under `/mnt/data/<service>/`):
  ```bash
  SOURCES=("/mnt/data")
  ```
- **Multiple unrelated dirs**:
  ```bash
  SOURCES=("/srv/services" "/home/me/photos")
  ```
- **Just one app**:
  ```bash
  SOURCES=("/var/lib/myapp")
  ```

### Telegram notifications

Telegram notifications are optional and best-effort. If Telegram API calls fail, backup execution still completes and keeps the normal cron/log behavior.

1. Create a bot with `@BotFather` and copy its token.
2. Start a chat with your bot (or add it to a group and send one message).
3. Get the target chat id (private or group).
4. Set these in `cradlebox.conf`:

```bash
TELEGRAM_ENABLED="true"
TELEGRAM_BOT_TOKEN="123456789:AA..."
TELEGRAM_CHAT_ID="123456789"
TELEGRAM_NOTIFY_ON_START="true"
TELEGRAM_NOTIFY_ON_SUCCESS="true"
TELEGRAM_NOTIFY_ON_FAILURE="true"
TELEGRAM_OUTPUT_MODE="tail"      # summary | tail | document
TELEGRAM_TAIL_LINES=80
TELEGRAM_MESSAGE_PREFIX="[cradlebox]"
```

Output modes:

- `summary`: only status metadata (host, archive name, duration, exit code on failure).
- `tail`: status metadata plus the log tail from this run.
- `document`: status metadata plus upload of the full run log as a Telegram document.

### `passphrase.env`

The Quickstart auto-generates a 32-byte random passphrase via `openssl rand -base64 32`. The file alone is NOT a backup of the passphrase. Copy it to two places:

1. Your password manager.
2. An offline copy (printed paper, second device, paper safe).

If your Vaultwarden / Bitwarden is what you're backing up, the password-manager copy is useless when you most need it; you'll need the passphrase BEFORE the manager is back online. The offline copy is the lifeline.

## Supported services

These come with batteries-included pre-hooks:

| Service | Hook name | What it does |
|---|---|---|
| Vaultwarden | `vaultwarden` | SQLite online backup |
| Nginx Proxy Manager | `nginx-proxy-manager` | SQLite online backup |
| Paperless-ngx | `paperless-ngx` | SQLite (default) or Postgres dump |
| Nextcloud | `nextcloud` | MySQL/MariaDB (default) or Postgres dump |
| Home Assistant | `home-assistant` | Documented noop, HA does its own native backups |
| AdGuard Home | `adguard-home` | Documented noop, files captured plain |

Enable the ones you run in `cradlebox.conf`:

```bash
ENABLED_HOOKS=(vaultwarden paperless-ngx)
```

### Configuring hook paths and credentials

Each hook ships with a default path that assumes the typical Docker compose layout: each service has its own subdirectory under `${SOURCES[0]}` (e.g. `/mnt/data/vaultwarden/`, `/mnt/data/proxy-manager/`). **If your services live elsewhere, you must override the path** by setting environment variables in `cradlebox.conf`, alongside `SOURCES` and `ENABLED_HOOKS`. The whole config file is sourced before any hook runs, so any variable you set there is visible to the hooks.

**vaultwarden**
- `VAULTWARDEN_DB` (default `${SOURCES[0]}/vaultwarden/db.sqlite3`)

**nginx-proxy-manager**
- `NPM_DB` (default `${SOURCES[0]}/proxy-manager/data/database.sqlite`)

**paperless-ngx**
- `PAPERLESS_DB_BACKEND` (default `sqlite`, set to `postgres` if your install uses Postgres)
- SQLite: `PAPERLESS_DB` (default `${SOURCES[0]}/paperless/data/db.sqlite3`)
- Postgres: `PAPERLESS_PG_DB` (default `paperless`), plus the standard `PGHOST` / `PGUSER` / `PGPASSWORD` env vars (or `~/.pgpass`)

**nextcloud**
- `NEXTCLOUD_DB_BACKEND` (default `mysql`, set to `postgres` for Postgres)
- MySQL/MariaDB: `NEXTCLOUD_DB_HOST` (default `localhost`), `NEXTCLOUD_DB_USER` (default `nextcloud`), `NEXTCLOUD_DB_NAME` (default `nextcloud`). Password via `~/.my.cnf`.
- Postgres: `NEXTCLOUD_DB_USER` (default `nextcloud`), `NEXTCLOUD_DB_NAME` (default `nextcloud`), plus `PGHOST` / `PGPASSWORD` (or `~/.pgpass`)

Example: Vaultwarden mounted at a non-default path, Nextcloud running on Postgres on a remote host.

```bash
ENABLED_HOOKS=(vaultwarden nextcloud)

VAULTWARDEN_DB="/srv/vw/data/db.sqlite3"

NEXTCLOUD_DB_BACKEND="postgres"
NEXTCLOUD_DB_USER="ncuser"
NEXTCLOUD_DB_NAME="nextcloud"
PGHOST="db.internal"
```

If a hook cannot find its DB at the resolved path, it exits non-zero and `cradlebox.sh` aborts before `borg create` runs. So a misconfigured path fails loudly on the first run, not silently months later.

Don't see your service? Adding a hook is a 5-line file. See `hooks.d/README.md` and `CONTRIBUTING.md`.

## How it works

`cradlebox.sh` is the entry point. On every run:

1. Loads `cradlebox.conf` and `passphrase.env` from the script's own directory.
2. Validates the config (required vars set, paths exist, `DUMPS_DIR` lives inside `SOURCES`).
3. For each hook in `ENABLED_HOOKS`, sources `hooks.d/<hook>.sh`. Hooks write consistent dumps into `DUMPS_DIR`.
4. Runs `borg create` over `SOURCES` (which includes the dumps).
5. Runs `borg prune` with the configured retention.
6. Runs `borg compact` once a week (configurable day).
7. An EXIT trap wipes `DUMPS_DIR` so a crashed run doesn't leak stale dumps.

`install-cron.sh` writes `/etc/cron.d/cradlebox` pointing at this checkout's `cradlebox.sh`. The cron entry is therefore versioned alongside the script: migrating to a new machine is just `git clone && ./install-cron.sh`. No hidden state in some user's crontab.

## Restore

cradlebox does not add a restore command. You use Borg directly:

```sh
source passphrase.env
borg list /path/to/repo                                  # list archives
borg list /path/to/repo::cradlebox-2026-04-15T03:30      # contents of one archive
borg extract /path/to/repo::cradlebox-2026-04-15T03:30   # extract everything to cwd
borg extract /path/to/repo::cradlebox-2026-04-15T03:30 path/to/specific/file
```

The SQLite dumps inside the archive are full `.db` files. Restore by overwriting the live one (with the service stopped). For SQL dumps, restore with `psql` or `mysql` after recreating the empty DB.

## FAQ

### Why bash and not Python?

Bash has zero install cost on Linux servers and minimum hidden behavior. The whole tool is shell-out-to-Borg with a config file and a hook directory. No reason to introduce a Python runtime.

### What if I lose my passphrase?

You can't recover the data. Save the passphrase **and** the key file (from `borg key export`) to two places: a password manager AND an offline location (printed paper, second device, paper safe). Important: do NOT keep the only copy inside the password manager you are backing up. If your Vaultwarden is the thing being recovered, you'll need this passphrase BEFORE Vaultwarden is back online.

### Can I back up to multiple Borg repos (e.g. local + offsite)?

Not built in yet. Easy to add: a second `borg create` call after the first in `cradlebox.sh`. PRs welcome.

### Where do I put cradlebox on the filesystem?

Wherever. The script self-locates via `${BASH_SOURCE[0]}` and the cron file is generated at install time, so cloning to `/home/you/services/cradlebox` or `/opt/cradlebox` or anywhere else all work the same.

### My service is not in the list. How do I back it up?

Two options:

1. Most things just need plain file backup, which Borg already does over your `SOURCES`. No hook needed.
2. If your service has a database that's actively written to (SQLite, Postgres, MySQL), write a hook. See `hooks.d/README.md`. It's usually a 5-line file.

## License

MIT. See `LICENSE`.

## Credits

- [BorgBackup](https://www.borgbackup.org/) does the actual backup work.
