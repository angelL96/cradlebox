# Vaultwarden pre-hook: consistent SQLite snapshot via the online backup API.
#
# Override the source path with the VAULTWARDEN_DB env var.
# Default assumes the typical Docker mount: <SOURCES[0]>/vaultwarden/db.sqlite3

VAULTWARDEN_DB="${VAULTWARDEN_DB:-${SOURCES[0]}/vaultwarden/db.sqlite3}"
dump_sqlite "${VAULTWARDEN_DB}" "vaultwarden.db"
