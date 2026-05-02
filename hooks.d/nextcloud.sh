# Nextcloud pre-hook.
#
# Nextcloud uses MySQL/MariaDB (default) or PostgreSQL.
# Set NEXTCLOUD_DB_BACKEND=postgres if you use Postgres.
#
# CAVEAT: this hook dumps the DB only. The data/ directory (user files) is
# captured by `borg create` as plain files. Under heavy write load there is a
# small window where the DB snapshot and data/ files can diverge. For most
# self-hosted instances this is fine. For paranoid setups, wrap cradlebox.sh
# in a script that calls `occ maintenance:mode --on` before and --off after.
#
# Required env (or use ~/.my.cnf / ~/.pgpass for the password):
#   mysql:    NEXTCLOUD_DB_HOST, NEXTCLOUD_DB_USER, NEXTCLOUD_DB_NAME
#   postgres: NEXTCLOUD_DB_USER, NEXTCLOUD_DB_NAME (PGHOST etc. for connection)

NEXTCLOUD_DB_BACKEND="${NEXTCLOUD_DB_BACKEND:-mysql}"

case "${NEXTCLOUD_DB_BACKEND}" in
    mysql|mariadb)
        dump_mysql "nextcloud.sql" \
            --host="${NEXTCLOUD_DB_HOST:-localhost}" \
            --user="${NEXTCLOUD_DB_USER:-nextcloud}" \
            "${NEXTCLOUD_DB_NAME:-nextcloud}"
        ;;
    postgres)
        dump_postgres "nextcloud.sql" \
            -h "${PGHOST:-localhost}" \
            -U "${NEXTCLOUD_DB_USER:-nextcloud}" \
            -d "${NEXTCLOUD_DB_NAME:-nextcloud}"
        ;;
    *)
        echo "ERROR: NEXTCLOUD_DB_BACKEND must be 'mysql' or 'postgres', got '${NEXTCLOUD_DB_BACKEND}'" >&2
        exit 1
        ;;
esac
