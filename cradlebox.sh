#!/usr/bin/env bash
# cradlebox - simple, hackable Borg backup wrapper for self-hosters.
# https://github.com/angelL96/cradlebox
#
# Usage: cradlebox.sh
#
# Reads cradlebox.conf and passphrase.env from the script's own directory,
# runs any enabled pre-hooks (DB dumps), creates a Borg archive, prunes old
# archives, and compacts on the configured weekday.
#
# Hooks loaded from hooks.d/<name>.sh have access to:
#   - SOURCES (array)         configured backup sources
#   - DUMPS_DIR (string)      where to write dump output
#   - SCRIPT_DIR (string)     this script's directory
#   - dump_sqlite             helper: SQLite online backup
#   - dump_postgres           helper: pg_dump wrapper
#   - dump_mysql              helper: mysqldump wrapper

set -euo pipefail

# ---- locate ourselves --------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_FILE="${SCRIPT_DIR}/cradlebox.conf"
PASSPHRASE_FILE="${SCRIPT_DIR}/passphrase.env"
EXCLUDE_FILE="${SCRIPT_DIR}/exclude.list"
HOOKS_DIR="${SCRIPT_DIR}/hooks.d"

# ---- load config -------------------------------------------------------------

if [[ ! -f "${CONF_FILE}" ]]; then
    echo "ERROR: ${CONF_FILE} not found." >&2
    echo "Copy cradlebox.conf.example to cradlebox.conf and edit it." >&2
    exit 1
fi
# shellcheck disable=SC1090
source "${CONF_FILE}"

if [[ ! -f "${PASSPHRASE_FILE}" ]]; then
    echo "ERROR: ${PASSPHRASE_FILE} not found." >&2
    echo "Copy passphrase.env.example to passphrase.env, set BORG_PASSPHRASE, chmod 600." >&2
    exit 1
fi
# shellcheck disable=SC1090
source "${PASSPHRASE_FILE}"

# Default ENABLED_HOOKS to empty array if user deleted it from their config.
[[ "${ENABLED_HOOKS+set}" == "set" ]] || ENABLED_HOOKS=()

# ---- validate config ---------------------------------------------------------

require_var() {
    local var_name="$1"
    if [[ -z "${!var_name:-}" ]]; then
        echo "ERROR: ${var_name} is not set in ${CONF_FILE}." >&2
        exit 1
    fi
}

require_var BORG_REPO_PATH
require_var DUMPS_DIR
require_var ARCHIVE_PREFIX
require_var COMPRESSION
require_var KEEP_DAILY
require_var KEEP_WEEKLY
require_var KEEP_MONTHLY
require_var COMPACT_DAY

if [[ -z "${BORG_PASSPHRASE:-}" ]]; then
    echo "ERROR: BORG_PASSPHRASE is not set. Check ${PASSPHRASE_FILE}." >&2
    exit 1
fi

if [[ ${#SOURCES[@]} -eq 0 ]]; then
    echo "ERROR: SOURCES is empty in ${CONF_FILE}. Add at least one path." >&2
    exit 1
fi

for src in "${SOURCES[@]}"; do
    if [[ ! -d "${src}" ]]; then
        echo "ERROR: SOURCES entry '${src}' is not a directory." >&2
        exit 1
    fi
done

if [[ ! -d "${BORG_REPO_PATH}" ]]; then
    echo "ERROR: BORG_REPO_PATH '${BORG_REPO_PATH}' does not exist." >&2
    echo "Initialize it with: borg init --encryption=repokey-blake2 ${BORG_REPO_PATH}" >&2
    exit 1
fi

# DUMPS_DIR must live inside one of SOURCES; otherwise dumps don't land in the archive.
dumps_in_sources=false
for src in "${SOURCES[@]}"; do
    case "${DUMPS_DIR}" in
        "${src}"/*) dumps_in_sources=true ;;
    esac
done
if ! $dumps_in_sources; then
    echo "ERROR: DUMPS_DIR (${DUMPS_DIR}) must be inside one of SOURCES." >&2
    echo "Otherwise the dumps won't be included in the archive." >&2
    exit 1
fi

export BORG_REPO="${BORG_REPO_PATH}"

# ---- cleanup trap ------------------------------------------------------------

cleanup() {
    rm -rf "${DUMPS_DIR}"
}
trap cleanup EXIT

mkdir -p "${DUMPS_DIR}"

# ---- helpers exposed to hooks ------------------------------------------------

# dump_sqlite <src_path> <out_name>
# Consistent SQLite snapshot via the online backup API. Works while the owning
# process is writing. Source is opened read-only, so it can't lock anything.
dump_sqlite() {
    local src="$1" out_name="$2"
    local out="${DUMPS_DIR}/${out_name}"
    if [[ ! -f "${src}" ]]; then
        echo ">> [warn] dump_sqlite: source ${src} does not exist, skipping" >&2
        return 0
    fi
    echo ">> dump_sqlite: ${src} -> ${out}"
    sqlite3 "file:${src}?mode=ro" ".backup '${out}'"
}

# dump_postgres <out_name> [pg_dump args...]
# Wraps pg_dump. Pass connection args (-h, -U, -d ...) or set PG* env vars
# / use ~/.pgpass for credentials.
dump_postgres() {
    local out_name="$1"
    shift
    local out="${DUMPS_DIR}/${out_name}"
    echo ">> dump_postgres: -> ${out}"
    pg_dump --no-owner --clean --if-exists "$@" > "${out}"
}

# dump_mysql <out_name> [mysqldump args...]
# Wraps mysqldump. Pass connection args (--host, --user, --password=...) or
# rely on ~/.my.cnf.
dump_mysql() {
    local out_name="$1"
    shift
    local out="${DUMPS_DIR}/${out_name}"
    echo ">> dump_mysql: -> ${out}"
    mysqldump --single-transaction --quick "$@" > "${out}"
}

# ---- run pre-hooks -----------------------------------------------------------

if [[ ${#ENABLED_HOOKS[@]} -gt 0 ]]; then
    echo ">> Running pre-hooks: ${ENABLED_HOOKS[*]}"
    for hook in "${ENABLED_HOOKS[@]}"; do
        hook_file="${HOOKS_DIR}/${hook}.sh"
        if [[ ! -f "${hook_file}" ]]; then
            echo "ERROR: hook '${hook}' is enabled but ${hook_file} does not exist." >&2
            exit 1
        fi
        echo ">> hook: ${hook}"
        # shellcheck disable=SC1090
        source "${hook_file}"
    done
fi

# ---- borg create -------------------------------------------------------------

ARCHIVE_NAME="${ARCHIVE_PREFIX}-$(date +%Y-%m-%dT%H:%M)"
echo ">> Creating archive ${ARCHIVE_NAME}"

borg_create_args=(
    --verbose --stats --show-rc
    --compression "${COMPRESSION}"
)
if [[ -f "${EXCLUDE_FILE}" ]]; then
    borg_create_args+=(--exclude-from "${EXCLUDE_FILE}")
fi

borg create "${borg_create_args[@]}" "::${ARCHIVE_NAME}" "${SOURCES[@]}"

# ---- borg prune --------------------------------------------------------------

echo ">> Pruning"
borg prune --list --show-rc \
    --keep-daily "${KEEP_DAILY}" \
    --keep-weekly "${KEEP_WEEKLY}" \
    --keep-monthly "${KEEP_MONTHLY}"

# ---- borg compact (weekly) ---------------------------------------------------

if [[ "${COMPACT_DAY}" != "0" ]] && [[ "$(date +%u)" == "${COMPACT_DAY}" ]]; then
    echo ">> Compacting"
    borg compact --verbose
fi

echo ">> Done"
