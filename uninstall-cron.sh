#!/usr/bin/env bash
# Removes the cron entry installed by install-cron.sh.
set -euo pipefail
TARGET="/etc/cron.d/cradlebox"

if [[ $EUID -ne 0 ]]; then
    exec sudo "$0" "$@"
fi

if [[ -f "${TARGET}" ]]; then
    rm "${TARGET}"
    echo ">> Removed ${TARGET}"
else
    echo ">> Nothing to remove (${TARGET} does not exist)"
fi
