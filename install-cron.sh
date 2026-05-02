#!/usr/bin/env bash
# Installs /etc/cron.d/cradlebox pointing at this checkout's cradlebox.sh.
# Idempotent: re-running overwrites with the current schedule.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="/etc/cron.d/cradlebox"
SCHEDULE="${SCHEDULE:-30 3 * * *}"   # override: SCHEDULE='0 4 * * *' ./install-cron.sh

if [[ $EUID -ne 0 ]]; then
    echo "This script needs root to write to /etc/cron.d/. Re-running with sudo..."
    exec sudo SCHEDULE="${SCHEDULE}" "$0" "$@"
fi

cat > "${TARGET}" <<EOF
# Managed by ${SCRIPT_DIR}/install-cron.sh, do not edit by hand.
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
${SCHEDULE} root ${SCRIPT_DIR}/cradlebox.sh >> ${SCRIPT_DIR}/cradlebox.log 2>&1
EOF
chmod 644 "${TARGET}"

echo ">> Installed ${TARGET}:"
cat "${TARGET}"
