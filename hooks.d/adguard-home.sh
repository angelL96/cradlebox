# AdGuard Home pre-hook (intentional noop).
#
# AdGuard Home stores config in AdGuardHome.yaml and runtime stats in
# stats.db / sessions.db. Despite the .db extension, those stats files are
# AdGuard's own binary format, NOT SQLite. `sqlite3 .backup` fails on them.
#
# All AdGuard files are captured by `borg create` as plain files. Nothing
# extra to do. This hook exists as documentation; enabling it is a noop.

echo ">> [adguard-home] noop: config and stats are captured as plain files. AdGuard does not use real SQLite."
