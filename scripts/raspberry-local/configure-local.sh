#!/usr/bin/env bash
#
# Pi Backup Toolkit - Local Raspberry Pi Configuration
#
# Interactive NFS destination setup with temporary mount validation.
# No permanent mount, backup execution, or reboot.
#

set -euo pipefail

CONFIG_DIR="/opt/workstation-backup"
CONFIG_FILE="${CONFIG_DIR}/host.conf"
TEST_MOUNT=""

fail() {
    echo "[ERROR] $*" >&2
    exit 1
}

cleanup() {
    if [ -z "$TEST_MOUNT" ]; then
        return
    fi

    if mountpoint -q "$TEST_MOUNT"; then
        if ! timeout 20 umount "$TEST_MOUNT"; then
            echo "[WARNING] NFS unmount failed: $TEST_MOUNT" >&2
            echo "[WARNING] Manual cleanup may be required." >&2
            return
        fi
    fi

    rmdir "$TEST_MOUNT" 2>/dev/null || true
}

trap cleanup EXIT

[ "$(id -u)" -eq 0 ] || fail "Root privileges required."

for command_name in findmnt lsblk ip mount umount mountpoint mktemp; do
    command -v "$command_name" >/dev/null 2>&1 ||
        fail "Required command missing: $command_name"
done

[ ! -e "$CONFIG_FILE" ] ||
    fail "Configuration already exists: $CONFIG_FILE"

HOST_NAME="$(hostname -s)"
ROOT_PARTITION="$(findmnt -n -o SOURCE /)"
BOOT_PARTITION="$(findmnt -n -o SOURCE /boot/firmware)"

[ -b "$ROOT_PARTITION" ] || fail "Root partition not detected."
[ -b "$BOOT_PARTITION" ] || fail "Boot partition not detected."

ROOT_PKNAME="$(lsblk -ndo PKNAME "$ROOT_PARTITION")"
BOOT_PKNAME="$(lsblk -ndo PKNAME "$BOOT_PARTITION")"

[ -n "$ROOT_PKNAME" ] || fail "System disk not detected."
[ "$ROOT_PKNAME" = "$BOOT_PKNAME" ] ||
    fail "Boot and root partitions are on different disks."

SYSTEM_DISK="/dev/${ROOT_PKNAME}"
[ -b "$SYSTEM_DISK" ] || fail "System disk does not exist."

NETWORK_INTERFACE="$(
    ip -o -4 route show default |
    awk 'NR == 1 {for (i=1; i<=NF; i++) if ($i=="dev") {print $(i+1); exit}}'
)"

[ -n "$NETWORK_INTERFACE" ] ||
    fail "Network interface not detected."

HOST_IP="$(
    ip -o -4 addr show dev "$NETWORK_INTERFACE" |
    awk 'NR == 1 {split($4,a,"/"); print a[1]}'
)"

[ -n "$HOST_IP" ] || fail "IPv4 address not detected."

STORAGE_SIZE="$(lsblk -dn -o SIZE "$SYSTEM_DISK" | tr -d ' ')"
STORAGE_TYPE="$(lsblk -dn -o TRAN "$SYSTEM_DISK" | tr -d ' ')"
[ -n "$STORAGE_TYPE" ] || STORAGE_TYPE="unknown"

echo "=================================================="
echo "           PI BACKUP TOOLKIT SETUP"
echo "=================================================="
echo
echo "Hostname:       $HOST_NAME"
echo "IP address:     $HOST_IP"
echo "System disk:    $SYSTEM_DISK"
echo "Boot partition: $BOOT_PARTITION"
echo "Root partition: $ROOT_PARTITION"
echo "Network:        $NETWORK_INTERFACE"
echo
echo "Backup destination: NFS network storage"
echo

read -r -p "NFS server IPv4 address: " NAS_IP

[[ "$NAS_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] ||
    fail "Invalid IPv4 address."

IFS=. read -r -a IP_PARTS <<< "$NAS_IP"
for octet in "${IP_PARTS[@]}"; do
    [ "$((10#$octet))" -le 255 ] ||
        fail "Invalid IPv4 address."
done

read -r -p "NFS export path: " NAS_EXPORT

[[ "$NAS_EXPORT" == /* ]] ||
    fail "Export path must be absolute."

[[ "$NAS_EXPORT" != *[[:space:]]* ]] ||
    fail "Export path must not contain whitespace."

read -r -p "NFS version [4.2]: " NFS_VERSION
NFS_VERSION="${NFS_VERSION:-4.2}"

case "$NFS_VERSION" in
    4|4.1|4.2) ;;
    *) fail "Unsupported NFS version." ;;
esac

read -r -p "Create a hostname subdirectory? [Y/n]: " CREATE_SUBDIR

case "$CREATE_SUBDIR" in
    ""|y|Y|yes|YES)
        NAS_PATH="${NAS_EXPORT%/}/${HOST_NAME}"
        ;;
    n|N|no|NO)
        NAS_PATH="$NAS_EXPORT"
        ;;
    *)
        fail "Invalid selection."
        ;;
esac

echo
echo "Backup target: ${NAS_IP}:${NAS_PATH}"
echo
read -r -p "Test and save this destination? [y/N]: " CONFIRM

case "$CONFIRM" in
    y|Y|yes|YES) ;;
    *) echo "Cancelled."; exit 0 ;;
esac

echo
echo "Checking NFS destination..."

TEST_MOUNT="$(mktemp -d /mnt/pi-backup-nfs-test.XXXXXXXX)"

timeout 30 mount -t nfs \
    -o "rw,hard,vers=${NFS_VERSION},proto=tcp,timeo=600,retrans=2" \
    "${NAS_IP}:${NAS_EXPORT}" \
    "$TEST_MOUNT" ||
    fail "NFS mount failed. Check server, export and permissions."

if [ "$NAS_PATH" != "$NAS_EXPORT" ]; then
    mkdir -p "${TEST_MOUNT}/${HOST_NAME}" ||
        fail "Cannot create backup directory."
    TEST_DIRECTORY="${TEST_MOUNT}/${HOST_NAME}"
else
    TEST_DIRECTORY="$TEST_MOUNT"
fi

TEST_FILE="${TEST_DIRECTORY}/.pi-backup-write-test-$$"

( umask 077; : > "$TEST_FILE" ) ||
    fail "Backup destination is not writable."

rm -f -- "$TEST_FILE" ||
    fail "Cannot remove temporary test file."

timeout 20 umount "$TEST_MOUNT" ||
    fail "Cannot unmount NFS destination."

rmdir "$TEST_MOUNT"
TEST_MOUNT=""

install -d -m 0755 "$CONFIG_DIR"
umask 077

cat > "$CONFIG_FILE" <<CONFIG
#
# Pi Backup Toolkit - Local Raspberry Pi Configuration
#
HOSTNAME=${HOST_NAME}
IP_ADDRESS=${HOST_IP}

STORAGE_TYPE=${STORAGE_TYPE}
STORAGE_SIZE=${STORAGE_SIZE}

ROOT_DEVICE=${SYSTEM_DISK}
BOOT_PARTITION=${BOOT_PARTITION}
ROOT_PARTITION=${ROOT_PARTITION}

NETWORK_INTERFACE=${NETWORK_INTERFACE}
NETWORK_MODE=dhcp

BACKUP_MOUNT=/mnt/raspi-backups
BACKUP_TARGET=${NAS_IP}:${NAS_PATH}
NFS_VERSION=${NFS_VERSION}

RETENTION=10

DIAG_SERVER=
DIAG_PORT=5514
CONFIG

chmod 0644 "$CONFIG_FILE"

echo
echo "[OK] NFS destination verified."
echo "[OK] Configuration saved: $CONFIG_FILE"
echo "[OK] Temporary NFS mount removed."
echo
echo "No permanent mount configured."
echo "No backup started."
echo "No reboot performed."
