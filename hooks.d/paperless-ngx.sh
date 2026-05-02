# Paperless-ngx pre-hook.
#
# Paperless can run on SQLite (default for small installs) or Postgres.
# Set PAPERLESS_DB_BACKEND=postgres if you use Postgres.
#
# SQLite path override: PAPERLESS_DB
#   default: <SOURCES[0]>/paperless/data/db.sqlite3
#
# Postgres credentials: rely on PGHOST, PGUSER, PGDATABASE env vars or
# ~/.pgpass for the password.
# Override the dumped database name with PAPERLESS_PG_DB (default: paperless).

PAPERLESS_DB_BACKEND="${PAPERLESS_DB_BACKEND:-sqlite}"

case "${PAPERLESS_DB_BACKEND}" in
    sqlite)
        PAPERLESS_DB="${PAPERLESS_DB:-${SOURCES[0]}/paperless/data/db.sqlite3}"
        dump_sqlite "${PAPERLESS_DB}" "paperless.db"
        ;;
    postgres)
        dump_postgres "paperless.sql" \
            -h "${PGHOST:-localhost}" \
            -U "${PGUSER:-paperless}" \
            -d "${PAPERLESS_PG_DB:-paperless}"
        ;;
    *)
        echo "ERROR: PAPERLESS_DB_BACKEND must be 'sqlite' or 'postgres', got '${PAPERLESS_DB_BACKEND}'" >&2
        exit 1
        ;;
esac
