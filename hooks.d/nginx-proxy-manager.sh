# Nginx Proxy Manager (NPM) pre-hook: SQLite online backup.
#
# NPM also keeps Let's Encrypt certs as plain files under data/. Those are
# captured directly by `borg create`, no extra hook needed.
#
# Override with NPM_DB. Default: <SOURCES[0]>/proxy-manager/data/database.sqlite

NPM_DB="${NPM_DB:-${SOURCES[0]}/proxy-manager/data/database.sqlite}"
dump_sqlite "${NPM_DB}" "nginx-proxy-manager.db"
