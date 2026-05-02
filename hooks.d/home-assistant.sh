# Home Assistant pre-hook (intentional noop).
#
# Home Assistant has its own scheduled backup feature that writes consistent
# tarballs to <config>/backups/. `borg create` picks those up as plain files.
# There is no value in dumping the recorder DB separately. HA's native backup
# already includes it consistently.
#
# This hook exists as documentation. Enabling it does nothing besides print a
# reminder. If you don't have a backup automation set up:
# https://www.home-assistant.io/integrations/backup/

echo ">> [home-assistant] noop: HA's own backup automation handles this. Make sure you have one configured."
