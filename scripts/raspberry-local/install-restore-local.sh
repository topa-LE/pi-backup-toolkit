#!/usr/bin/env bash
#
# Pi Backup Toolkit
# Raspberry Pi Local Restore Installer
#
# Initial implementation: validation only.
# No installation, boot modification or reboot.
#

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
BASE="$(cd -- "${SCRIPT_DIR}/../.." && pwd -P)"

SOURCE_DIR="${BASE}/lib/raspberry-offline"

case "${1:-}" in
    ""|--check|--install-files)
        ;;
    *)
        echo "ERROR: Unsupported argument: $1" >&2
        echo "Usage: $0 [--check|--install-files]" >&2
        exit 64
        ;;
esac

[[ "$#" -le 1 ]] || {
    echo "ERROR: Too many arguments." >&2
    exit 64
}

echo "===== RESTORE INSTALLATION PREFLIGHT ====="

for FILE in \
    "${SOURCE_DIR}/restore-engine.sh" \
    "${SOURCE_DIR}/restore-verify.sh" \
    "${SOURCE_DIR}/initramfs-tools/hooks/pi_restore" \
    "${SOURCE_DIR}/initramfs-tools/scripts/init-premount/pi_restore"
do
    [ -s "$FILE" ] || {
        echo "ERROR: Required source missing: $FILE" >&2
        exit 1
    }

    sh -n "$FILE"

    echo "[OK] $FILE"
done

echo
echo "Restore source validation completed."
echo "No installation performed."
echo "No boot configuration modified."
echo "No reboot performed."

if [[ "${1:-}" == "--install-files" ]]; then
    [[ "$(id -u)" -eq 0 ]] || {
        echo "ERROR: Installation requires root." >&2
        exit 1
    }

    TARGET_DIR="/opt/workstation-backup"
    HOOK_DIR="/etc/initramfs-tools/hooks"
    PREMOUNT_DIR="/etc/initramfs-tools/scripts/init-premount"

    echo
    echo "===== INSTALLING RESTORE COMPONENTS ====="

    install -d -m 0755         "$TARGET_DIR" "$HOOK_DIR" "$PREMOUNT_DIR"

    install -m 0755         "${SOURCE_DIR}/restore-engine.sh"         "${TARGET_DIR}/restore-engine.sh"
    install -m 0644 "${SOURCE_DIR}/restore-verify.sh" "${TARGET_DIR}/restore-verify.sh"

    install -m 0755         "${SOURCE_DIR}/initramfs-tools/hooks/pi_restore"         "${HOOK_DIR}/pi_restore"

    install -m 0755         "${SOURCE_DIR}/initramfs-tools/scripts/init-premount/pi_restore"         "${PREMOUNT_DIR}/pi_restore"

    echo "[OK] Restore components installed."
    echo "No initramfs generated."
    echo "No boot configuration modified."
    echo "No reboot performed."
fi
