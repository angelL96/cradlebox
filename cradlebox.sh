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

set -Eeuo pipefail

# ---- locate ourselves --------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_FILE="${SCRIPT_DIR}/cradlebox.conf"
PASSPHRASE_FILE="${SCRIPT_DIR}/passphrase.env"
EXCLUDE_FILE="${SCRIPT_DIR}/exclude.list"
HOOKS_DIR="${SCRIPT_DIR}/hooks.d"

# ---- runtime metadata --------------------------------------------------------

RUN_STARTED_EPOCH="$(date +%s)"
RUN_STARTED_ISO="$(date -Is)"
RUN_HOST="$(hostname -s 2>/dev/null || hostname)"
RUN_LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/cradlebox-run.XXXXXX.log")"
ARCHIVE_NAME="(not created)"
LAST_ERROR_COMMAND=""
TELEGRAM_READY="false"

exec > >(tee -a "${RUN_LOG_FILE}") 2>&1

# ---- utility helpers ---------------------------------------------------------

is_true() {
    [[ "${1,,}" == "true" ]]
}

truncate_text() {
    local text="$1" limit="$2"
    local suffix=$'\n...[truncated]'
    if (( ${#text} > limit )); then
        local keep=$((limit - ${#suffix}))
        if (( keep < 0 )); then
            keep=0
        fi
        text="${text:0:keep}${suffix}"
    fi
    printf '%s' "${text}"
}

redact_known_secrets() {
    local text="$1"
    if [[ -n "${BORG_PASSPHRASE:-}" ]]; then
        text="${text//${BORG_PASSPHRASE}/[REDACTED]}"
    fi
    if [[ -n "${TELEGRAM_BOT_TOKEN:-}" ]]; then
        text="${text//${TELEGRAM_BOT_TOKEN}/[REDACTED]}"
    fi
    printf '%s' "${text}"
}

format_duration() {
    local total="$1"
    local hours=$((total / 3600))
    local mins=$(((total % 3600) / 60))
    local secs=$((total % 60))
    if (( hours > 0 )); then
        printf '%dh %dm %ds' "${hours}" "${mins}" "${secs}"
    elif (( mins > 0 )); then
        printf '%dm %ds' "${mins}" "${secs}"
    else
        printf '%ds' "${secs}"
    fi
}

telegram_prefix() {
    if [[ -n "${TELEGRAM_MESSAGE_PREFIX}" ]]; then
        printf '%s ' "${TELEGRAM_MESSAGE_PREFIX}"
    fi
}

telegram_send_message() {
    local message="$1"
    if [[ "${TELEGRAM_READY}" != "true" ]]; then
        return 0
    fi

    message="$(redact_known_secrets "${message}")"
    message="$(truncate_text "${message}" 4096)"

    if ! curl -fsS --max-time 20 \
        --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
        --data-urlencode "text=${message}" \
        "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" >/dev/null; then
        echo ">> [warn] Telegram sendMessage failed (ignored)" >&2
    fi

    return 0
}

telegram_send_document() {
    local file_path="$1" caption="$2"
    if [[ "${TELEGRAM_READY}" != "true" ]]; then
        return 0
    fi
    if [[ ! -s "${file_path}" ]]; then
        return 0
    fi

    caption="$(redact_known_secrets "${caption}")"
    caption="$(truncate_text "${caption}" 1024)"

    if ! curl -fsS --max-time 60 \
        -F "chat_id=${TELEGRAM_CHAT_ID}" \
        -F "caption=${caption}" \
        -F "document=@${file_path}" \
        "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendDocument" >/dev/null; then
        echo ">> [warn] Telegram sendDocument failed (ignored)" >&2
    fi

    return 0
}

telegram_send_output_tail() {
    local base_message="$1"
    local tail_text full_message

    tail_text="$(tail -n "${TELEGRAM_TAIL_LINES}" "${RUN_LOG_FILE}" 2>/dev/null || true)"
    if [[ -z "${tail_text}" ]]; then
        telegram_send_message "${base_message}"
        return 0
    fi

    tail_text="$(truncate_text "${tail_text}" 2800)"
    full_message="${base_message}"$'\n\n'"Recent log tail (${TELEGRAM_TAIL_LINES} lines):"$'\n'"${tail_text}"
    telegram_send_message "${full_message}"
}

telegram_send_run_output() {
    local base_message="$1"

    case "${TELEGRAM_OUTPUT_MODE}" in
        summary)
            telegram_send_message "${base_message}"
            ;;
        tail)
            telegram_send_output_tail "${base_message}"
            ;;
        document)
            telegram_send_message "${base_message}"
            telegram_send_document "${RUN_LOG_FILE}" "$(telegram_prefix)run log (${RUN_HOST})"
            ;;
    esac

    return 0
}

on_error() {
    LAST_ERROR_COMMAND="${BASH_COMMAND:-unknown}"
}
trap on_error ERR

on_exit() {
    local exit_code="$1"
    local duration_seconds ended_iso base_message

    set +e

    duration_seconds=$(( $(date +%s) - RUN_STARTED_EPOCH ))
    ended_iso="$(date -Is)"

    if [[ "${TELEGRAM_READY}" == "true" ]]; then
        if [[ "${exit_code}" -eq 0 ]] && is_true "${TELEGRAM_NOTIFY_ON_SUCCESS}"; then
            base_message="$(telegram_prefix)Backup succeeded on ${RUN_HOST}"$'\n'"Archive: ${ARCHIVE_NAME}"$'\n'"Started: ${RUN_STARTED_ISO}"$'\n'"Finished: ${ended_iso}"$'\n'"Duration: $(format_duration "${duration_seconds}")"
            telegram_send_run_output "${base_message}"
        elif [[ "${exit_code}" -ne 0 ]] && is_true "${TELEGRAM_NOTIFY_ON_FAILURE}"; then
            base_message="$(telegram_prefix)Backup failed on ${RUN_HOST} (exit ${exit_code})"$'\n'"Archive: ${ARCHIVE_NAME}"$'\n'"Started: ${RUN_STARTED_ISO}"$'\n'"Finished: ${ended_iso}"$'\n'"Duration: $(format_duration "${duration_seconds}")"
            if [[ -n "${LAST_ERROR_COMMAND}" ]]; then
                base_message+=$'\n'"Error context: ${LAST_ERROR_COMMAND}"
            fi
            telegram_send_run_output "${base_message}"
        fi
    fi

    if [[ -n "${DUMPS_DIR:-}" ]]; then
        rm -rf "${DUMPS_DIR}" || true
    fi
    rm -f "${RUN_LOG_FILE}" || true
}
trap 'on_exit "$?"' EXIT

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

# Telegram defaults.
TELEGRAM_ENABLED="${TELEGRAM_ENABLED:-false}"
TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:-}"
TELEGRAM_NOTIFY_ON_START="${TELEGRAM_NOTIFY_ON_START:-true}"
TELEGRAM_NOTIFY_ON_SUCCESS="${TELEGRAM_NOTIFY_ON_SUCCESS:-true}"
TELEGRAM_NOTIFY_ON_FAILURE="${TELEGRAM_NOTIFY_ON_FAILURE:-true}"
TELEGRAM_OUTPUT_MODE="${TELEGRAM_OUTPUT_MODE:-tail}"
TELEGRAM_TAIL_LINES="${TELEGRAM_TAIL_LINES:-80}"
TELEGRAM_MESSAGE_PREFIX="${TELEGRAM_MESSAGE_PREFIX:-[cradlebox]}"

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

if is_true "${TELEGRAM_ENABLED}"; then
    if ! command -v curl >/dev/null 2>&1; then
        echo ">> [warn] TELEGRAM_ENABLED=true but curl is not installed; disabling Telegram" >&2
    elif [[ -z "${TELEGRAM_BOT_TOKEN}" ]] || [[ -z "${TELEGRAM_CHAT_ID}" ]]; then
        echo ">> [warn] TELEGRAM_ENABLED=true but TELEGRAM_BOT_TOKEN/TELEGRAM_CHAT_ID is missing; disabling Telegram" >&2
    else
        case "${TELEGRAM_OUTPUT_MODE}" in
            summary|tail|document) ;;
            *)
                echo ">> [warn] Invalid TELEGRAM_OUTPUT_MODE='${TELEGRAM_OUTPUT_MODE}', defaulting to tail" >&2
                TELEGRAM_OUTPUT_MODE="tail"
                ;;
        esac

        if ! [[ "${TELEGRAM_TAIL_LINES}" =~ ^[0-9]+$ ]] || [[ "${TELEGRAM_TAIL_LINES}" -le 0 ]]; then
            echo ">> [warn] Invalid TELEGRAM_TAIL_LINES='${TELEGRAM_TAIL_LINES}', defaulting to 80" >&2
            TELEGRAM_TAIL_LINES=80
        fi

        TELEGRAM_READY="true"
    fi
fi

export BORG_REPO="${BORG_REPO_PATH}"

mkdir -p "${DUMPS_DIR}"

# ---- start notification ------------------------------------------------------

if [[ "${TELEGRAM_READY}" == "true" ]] && is_true "${TELEGRAM_NOTIFY_ON_START}"; then
    telegram_send_message "$(telegram_prefix)Backup started on ${RUN_HOST}"$'\n'"Started: ${RUN_STARTED_ISO}"
fi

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
