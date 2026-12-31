#!/usr/bin/env bash
#
# Pi Backup Toolkit - Raspberry Pi Local Installer
#
# Reuses the proven offline backup engine and initramfs hooks.
# Creates a dedicated backup initramfs without changing normal boot.
#

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
BASE="$(cd -- "${SCRIPT_DIR}/../.." && pwd -P)"

SOURCE_DIR="${BASE}/lib/raspberry-offline"
TARGET_DIR="/opt/workstation-backup"
HOOK_DIR="/etc/initramfs-tools/hooks"
PREMOUNT_DIR="/etc/initramfs-tools/scripts/init-premount"
BOOT_DIR="/boot/firmware"
BACKUP_INITRAMFS="${BOOT_DIR}/workstation-backup-initramfs8"

fail()
{
    echo "ERROR: $*" >&2
    exit 1
}

[ "$(id -u)" -eq 0 ] ||
    fail "Run this installer as root on the Raspberry Pi."

for CMD in install mkinitramfs lsinitramfs cmp sha256sum; do
    command -v "$CMD" >/dev/null 2>&1 ||
        fail "Required command missing: $CMD"
done

for FILE in \
    "${SOURCE_DIR}/backup-engine.sh" \
    "${SOURCE_DIR}/initramfs-tools/hooks/workstation_backup" \
    "${SOURCE_DIR}/initramfs-tools/hooks/workstation_runtime_libs" \
    "${SOURCE_DIR}/initramfs-tools/scripts/init-premount/workstation_backup"
do
    [ -s "$FILE" ] ||
        fail "Required source file missing: $FILE"
done

[ -s "${TARGET_DIR}/host.conf" ] ||
    fail "Host configuration missing: ${TARGET_DIR}/host.conf"

[ -d "$BOOT_DIR" ] ||
    fail "Raspberry Pi firmware directory missing."

[ -f "${BOOT_DIR}/cmdline.txt" ] ||
    fail "Normal boot command line missing."

echo "===== 1. INSTALLING EXISTING BACKUP COMPONENTS ====="

install -d -m 0755 \
    "$TARGET_DIR" \
    "$HOOK_DIR" \
    "$PREMOUNT_DIR"

install -m 0755 \
    "${SOURCE_DIR}/backup-engine.sh" \
    "${TARGET_DIR}/backup-engine.sh"

install -m 0755 \
    "${SOURCE_DIR}/initramfs-tools/hooks/workstation_backup" \
    "${HOOK_DIR}/workstation_backup"

install -m 0755 \
    "${SOURCE_DIR}/initramfs-tools/hooks/workstation_runtime_libs" \
    "${HOOK_DIR}/workstation_runtime_libs"

install -m 0755 \
    "${SOURCE_DIR}/initramfs-tools/scripts/init-premount/workstation_backup" \
    "${PREMOUNT_DIR}/workstation_backup"

echo
echo "===== 2. VERIFYING INSTALLED COMPONENTS ====="

for PAIR in \
    "backup-engine.sh:${TARGET_DIR}/backup-engine.sh" \
    "initramfs-tools/hooks/workstation_backup:${HOOK_DIR}/workstation_backup" \
    "initramfs-tools/hooks/workstation_runtime_libs:${HOOK_DIR}/workstation_runtime_libs" \
    "initramfs-tools/scripts/init-premount/workstation_backup:${PREMOUNT_DIR}/workstation_backup"
do
    SOURCE="${PAIR%%:*}"
    TARGET="${PAIR#*:}"

    cmp -s "${SOURCE_DIR}/${SOURCE}" "$TARGET" ||
        fail "Installed file differs: $TARGET"

    echo "[✓] $TARGET"
done

echo
echo "===== 3. BUILDING DEDICATED BACKUP INITRAMFS ====="

KERNEL_VERSION="$(uname -r)"
TEMP_INITRAMFS="$(mktemp "${BOOT_DIR}/.backup-initramfs.XXXXXX")"

trap 'rm -f "$TEMP_INITRAMFS"' EXIT

mkinitramfs -o "$TEMP_INITRAMFS" "$KERNEL_VERSION" ||
    fail "Initramfs build failed."

[ -s "$TEMP_INITRAMFS" ] ||
    fail "Generated initramfs is empty."

echo
echo "===== 4. VERIFYING INITRAMFS CONTENTS ====="

CONTENTS="$(lsinitramfs "$TEMP_INITRAMFS")" ||
    fail "Cannot inspect generated initramfs."

for REQUIRED in \
    "etc/workstation-backup/host.conf" \
    "usr/lib/workstation-backup/backup-engine.sh" \
    "scripts/init-premount/workstation_backup"
do
    grep -Fxq "$REQUIRED" <<< "$CONTENTS" ||
        fail "Missing initramfs component: $REQUIRED"

    echo "[✓] $REQUIRED"
done

grep -Eq '(^|/)libgcc_s\.so\.1$' <<< "$CONTENTS" ||
    fail "libgcc_s.so.1 missing inside initramfs."

echo "[✓] libgcc_s.so.1"

echo
echo "===== 5. PREPARING DEDICATED TRYBOOT CONFIGURATION ====="

TRYBOOT_CONFIG="${BOOT_DIR}/tryboot.txt"
BACKUP_CMDLINE="${BOOT_DIR}/workstation-backup-cmdline.txt"

[ ! -L "$TRYBOOT_CONFIG" ] ||
    fail "Tryboot configuration must not be a symbolic link."

[ ! -L "$BACKUP_CMDLINE" ] ||
    fail "Backup command line must not be a symbolic link."

if [ -e "$TRYBOOT_CONFIG" ]; then
    grep -Fxq "kernel=kernel8.img" "$TRYBOOT_CONFIG" ||
        fail "Existing tryboot.txt uses a different kernel."

    grep -Fxq "cmdline=workstation-backup-cmdline.txt" "$TRYBOOT_CONFIG" ||
        fail "Existing tryboot.txt uses a different command line."

    grep -Fxq "initramfs workstation-backup-initramfs8 followkernel" "$TRYBOOT_CONFIG" ||
        fail "Existing tryboot.txt uses a different initramfs."

    echo "[✓] Existing compatible tryboot.txt preserved."
else
    cat > "$TRYBOOT_CONFIG" <<'TRYBOOT'
# Pi Backup Toolkit - Dedicated Offline Backup Boot
auto_initramfs=0

[all]
kernel=kernel8.img
cmdline=workstation-backup-cmdline.txt
initramfs workstation-backup-initramfs8 followkernel
TRYBOOT

    chmod 0644 "$TRYBOOT_CONFIG"
    echo "[✓] Dedicated tryboot.txt created."
fi

if [ -e "$BACKUP_CMDLINE" ]; then
    if grep -qw 'workstation_backup_run=1' "$BACKUP_CMDLINE"; then
        fail "An offline backup is already armed."
    fi

    echo "[✓] Existing inactive backup command line preserved."
else
    NORMAL="$(tr '\n' ' ' < "${BOOT_DIR}/cmdline.txt" | sed 's/[[:space:]]*$//')"

    [ -n "$NORMAL" ] ||
        fail "Normal kernel command line is empty."

    printf '%s\n' "${NORMAL} workstation_backup=1" > "$BACKUP_CMDLINE"
    chmod 0644 "$BACKUP_CMDLINE"

    echo "[✓] Inactive backup command line created."
fi

echo
echo "===== 6. INSTALLING VERIFIED INITRAMFS ====="

chmod 0644 "$TEMP_INITRAMFS"
if [ -e "$BACKUP_INITRAMFS" ]; then
    if cmp -s "$TEMP_INITRAMFS" "$BACKUP_INITRAMFS"; then
        echo "[✓] Existing backup initramfs is identical."
        rm -f "$TEMP_INITRAMFS"
    else
        fail "Backup initramfs already exists. Refusing to overwrite it."
    fi
else
    mv "$TEMP_INITRAMFS" "$BACKUP_INITRAMFS" ||
        fail "Could not install backup initramfs."
fi

sync

echo "[✓] $BACKUP_INITRAMFS"

echo
echo "=================================================="
echo "         LOCAL INSTALLATION COMPLETED"
echo "=================================================="
echo
echo "Kernel: $KERNEL_VERSION"
echo "Backup initramfs: $BACKUP_INITRAMFS"
echo "Normal boot configuration: unchanged"
echo "No reboot performed."

echo
echo "===== 7. INSTALLING LOCAL CONTROL COMPONENTS ====="

LOCAL_BIN_DIR="/usr/local/bin"
LOCAL_LIB_DIR="/usr/local/lib/pi-backup-toolkit"
SYSTEMD_DIR="/etc/systemd/system"

install -d -m 0755 \
    "$LOCAL_BIN_DIR" \
    "$LOCAL_LIB_DIR" \
    "$SYSTEMD_DIR"

install -m 0755 \
    "${SCRIPT_DIR}/backup-local" \
    "${LOCAL_BIN_DIR}/backup-local"

install -m 0755 \
    "${SCRIPT_DIR}/backup-finalize" \
    "${LOCAL_LIB_DIR}/backup-finalize"

install -m 0644 \
    "${SCRIPT_DIR}/pi-backup-finalize.service" \
    "${SYSTEMD_DIR}/pi-backup-finalize.service"

echo "[✓] Local backup starter installed."
echo "[✓] Backup finalizer installed."
echo "[✓] Systemd service installed."

echo
echo "===== 8. VERIFYING LOCAL CONTROL COMPONENTS ====="

cmp -s \
    "${SCRIPT_DIR}/backup-local" \
    "${LOCAL_BIN_DIR}/backup-local" ||
    fail "Local backup starter verification failed."

cmp -s \
    "${SCRIPT_DIR}/backup-finalize" \
    "${LOCAL_LIB_DIR}/backup-finalize" ||
    fail "Backup finalizer verification failed."

cmp -s \
    "${SCRIPT_DIR}/pi-backup-finalize.service" \
    "${SYSTEMD_DIR}/pi-backup-finalize.service" ||
    fail "Systemd service verification failed."

systemctl daemon-reload ||
    fail "Systemd daemon reload failed."

systemctl enable pi-backup-finalize.service ||
    fail "Could not enable backup finalizer."

echo "[✓] Local control components verified."
echo "[✓] Backup finalizer enabled."

echo
echo "===== LOCAL BACKUP INSTALLATION READY ====="
echo "Run 'backup-local --check' before starting a backup."
echo "No reboot performed."

echo
echo "===== 9. INSTALLING LOCAL BACKUP STATUS ====="

install -m 0755 \
    "${SCRIPT_DIR}/backup-status" \
    "${LOCAL_BIN_DIR}/backup-status"

cmp -s \
    "${SCRIPT_DIR}/backup-status" \
    "${LOCAL_BIN_DIR}/backup-status" ||
    fail "Backup status installation verification failed."

echo "[✓] Backup status installed and verified."

echo
echo "===== 10. LOCAL COMMANDS ====="
echo
echo "Check backup readiness:"
echo "  sudo backup-local --check"
echo
echo "Start offline backup:"
echo "  sudo backup-local --start"
echo
echo "Check backup result after reboot:"
echo "  sudo backup-status"
echo
echo "No reboot performed."
