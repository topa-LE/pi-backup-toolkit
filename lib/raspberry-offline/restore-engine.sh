#!/bin/sh
# Pi Backup Toolkit - Raspberry Pi offline restore engine.
# Same-disk restoration with exact partition layout validation.

set -eu
set -o pipefail

export LC_ALL=C
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
umask 077

MODE="${1:-}"
BACKUP_ID="${2:-}"
EXPECTED_PIN="${3:-}"
WORK=""
MOUNTED=0

log()
{
    printf '[pi-restore] %s\n' "$*"
}

fail()
{
    log "ERROR: $*" >&2
    exit 1
}

persist_preflight_result()
(
    set -eu

    RESULT_RC="$1"

    [ "$MODE" = check ] || exit 0

    if [ -z "${RESTORE_DIAGNOSTIC_TARGET:-}" ]; then
        log "RESTORE_DIAGNOSTICS=NOT_CONFIGURED"
        exit 0
    fi

    [ -n "${BACKUP_TARGET:-}" ] &&
        [ "$RESTORE_DIAGNOSTIC_TARGET" != "$BACKUP_TARGET" ] ||
        exit 1

    case "$RESTORE_DIAGNOSTIC_TARGET" in
        *:/restore-diagnostics|*:/restore-diagnostics/)
            ;;
        *:/*/restore-diagnostics|*:/*/restore-diagnostics/)
            ;;
        *)
            log "Invalid dedicated diagnostic export"
            exit 1
            ;;
    esac

    [ -n "${HOSTNAME:-}" ] &&
        [ -n "${NFS_VERSION:-}" ] &&
        [ -n "${WORK:-}" ] ||
        exit 1

    WRITER="$(dirname "$0")/restore-diagnostics.sh" || exit 1

    [ -x "$WRITER" ] || exit 1

    RUN_ID="$(/bin/busybox date -u +%Y%m%d-%H%M%S)" || exit 1
    DIAG_MOUNT="$WORK/restore-diagnostics"
    DIAG_MOUNTED=0

    mkdir -m 0700 "$DIAG_MOUNT" || {
        log "RESTORE_DIAGNOSTIC_MKDIR=FAIL"
        exit 1
    }

    diagnostic_cleanup()
    {
        DIAG_RC=$?
        trap - EXIT

        if [ "$DIAG_MOUNTED" -eq 1 ]; then
            if ! umount "$DIAG_MOUNT"; then
                log "RESTORE_DIAGNOSTIC_UNMOUNT=FAIL"
                exit 1
            fi
        fi

        rmdir "$DIAG_MOUNT" || exit 1
        exit "$DIAG_RC"
    }

    trap diagnostic_cleanup EXIT

    mount.nfs -n \
        -o "rw,nosuid,nodev,noexec,vers=$NFS_VERSION,proto=tcp,soft,timeo=30,retrans=2" \
        "$RESTORE_DIAGNOSTIC_TARGET" "$DIAG_MOUNT" || {
        log "RESTORE_DIAGNOSTIC_MOUNT=FAIL"
        exit 1
    }

    DIAG_MOUNTED=1

    STATUS=FAIL

    if [ "$RESULT_RC" -eq 0 ]; then
        STATUS=PASS
    fi

    /bin/busybox ash "$WRITER" \
        "$DIAG_MOUNT" "$HOSTNAME" "$RUN_ID" \
        "$BACKUP_ID" "$EXPECTED_PIN" \
        "$STATUS" "$RESULT_RC" || {
        log "RESTORE_DIAGNOSTIC_WRITE=FAIL"
        exit 1
    }

    exit 0
)

cleanup()
{
    RC=$?
    trap - EXIT

    if [ "$MOUNTED" -eq 1 ]; then
        if ! umount "$WORK/nas"; then
            log "Unable to unmount NAS"
            exit 1
        fi
    fi

    if [ "$MODE" = check ] && [ "$MOUNTED" -eq 1 ]; then
        if ! persist_preflight_result "$RC"; then
            log "RESTORE_DIAGNOSTICS=FAIL"
            RC=1
        fi
    fi

    if [ -n "$WORK" ]; then
        if [ "$MODE" = check ] &&
           [ -d "$WORK/restore-diagnostics" ]; then
            log "Diagnostic mountpoint remains; refusing recursive cleanup"
            exit 1
        fi

        rm -rf -- "$WORK"
    fi

    exit "$RC"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

case "$BACKUP_ID" in
    [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9])
        ;;
    *)
        fail "Invalid backup ID"
        ;;
esac

require_boot_token()
{
    awk -v key="$1" -v expected="$2" '
        {
            for (i=1; i<=NF; i++) {
                if (index($i, key "=") == 1) {
                    count++
                    if ($i != key "=" expected)
                        invalid=1
                }
            }
        }
        END {
            if (count != 1 || invalid)
                exit 1
        }
    ' /proc/cmdline ||
        fail "Restore boot authorization missing: $1"
}

case "$MODE" in
    plan)
        [ "$#" -eq 2 ] || fail "Invalid argument count"
        ;;
    check|restore)
        [ "$#" -eq 3 ] || fail "Invalid argument count"

        [ "${#EXPECTED_PIN}" -eq 64 ] ||
            fail "Invalid checksum manifest digest"

        case "$EXPECTED_PIN" in
            *[!0-9a-f]*)
                fail "Invalid checksum manifest digest"
                ;;
        esac

        ;;
    *)
        fail "Usage: restore-engine.sh plan ID or check|restore ID SHA256"
        ;;
esac

case "$MODE" in
    plan)
        ;;
    check)
        require_boot_token pi_restore 1
        require_boot_token pi_restore_id "$BACKUP_ID"
        require_boot_token pi_restore_sha256 "$EXPECTED_PIN"

        case " $(cat /proc/cmdline) " in
            *" pi_restore_write="*|*" workstation_backup=1 "*|*" workstation_backup_run=1 "*)
                fail "Conflicting preflight boot request"
                ;;
        esac
        ;;
    restore)
        require_boot_token pi_restore 1
        require_boot_token pi_restore_write 1
        require_boot_token pi_restore_id "$BACKUP_ID"
        require_boot_token pi_restore_sha256 "$EXPECTED_PIN"

        case " $(cat /proc/cmdline) " in
            *" workstation_backup=1 "*|*" workstation_backup_run=1 "*)
                fail "Conflicting backup boot request"
                ;;
        esac
        ;;
    *)
        fail "Usage: restore-engine.sh plan ID or check|restore ID SHA256"
        ;;
esac

[ "$(id -u)" -eq 0 ] || fail "Root required"

if [ "$MODE" = plan ]; then
    CONF="/opt/workstation-backup/host.conf"
else
    CONF="/etc/workstation-backup/host.conf"
fi

[ -f "$CONF" ] && [ ! -L "$CONF" ] ||
    fail "Invalid configuration file"

[ "$(stat -c %u "$CONF")" = 0 ] ||
    fail "Configuration must be owned by root"

. "$CONF"

: "${HOSTNAME:?}"
: "${ROOT_DEVICE:?}"
: "${BOOT_PARTITION:?}"
: "${ROOT_PARTITION:?}"
: "${BACKUP_TARGET:?}"
: "${NFS_VERSION:?}"

[ "$BOOT_PARTITION" != "$ROOT_PARTITION" ] ||
    fail "Partition identity conflict"

# USB storage may appear late during Raspberry Pi initramfs boot.
wait_for_block_devices()
{
    WAIT=0

    while :
    do
        if [ -b "$ROOT_DEVICE" ] &&
           [ -b "$BOOT_PARTITION" ] &&
           [ -b "$ROOT_PARTITION" ]; then
            log "All target block devices are available"
            return 0
        fi

        [ "$WAIT" -lt 60 ] ||
            fail "Target block devices unavailable after 60 seconds"

        /bin/busybox sleep 1
        WAIT=$((WAIT + 1))
    done
}

if [ "$MODE" != plan ]; then
    wait_for_block_devices
fi

for DEVICE in "$ROOT_DEVICE" "$BOOT_PARTITION" "$ROOT_PARTITION"
do
    [ -b "$DEVICE" ] ||
        fail "Block device missing: $DEVICE"
done

LIBRARY="$(dirname "$0")/restore-verify.sh"

[ -f "$LIBRARY" ] && [ ! -L "$LIBRARY" ] ||
    fail "Restore validation library missing"

. "$LIBRARY"

assert_offline()
{
    DISK_NAME="${ROOT_DEVICE##*/}"

    for DEVICE in "$BOOT_PARTITION" "$ROOT_PARTITION"
    do
        NAME="${DEVICE##*/}"

        SYS="$(readlink -f "/sys/class/block/$NAME")"

        [ "$(basename "$(dirname "$SYS")")" = "$DISK_NAME" ] ||
            fail "Partition does not belong to target disk"
    done

    for SYS in \
        "/sys/class/block/$DISK_NAME" \
        "/sys/class/block/$DISK_NAME"/*
    do
        [ -f "$SYS/dev" ] || continue

        DEVNO="$(cat "$SYS/dev")"

        if awk -v dev="$DEVNO" '
            $3 == dev { found=1 }
            END { exit !found }
        ' /proc/self/mountinfo
        then
            fail "Target device is mounted: $DEVNO"
        fi

        for HOLDER in "$SYS"/holders/*
        do
            [ ! -e "$HOLDER" ] ||
                fail "Target has an active block-device holder"
        done
    done

    awk 'END { exit (NR > 1) }' /proc/swaps ||
        fail "Swap is active"

    log "Target disk and partitions are offline"
}

if [ "$MODE" != plan ]; then
    assert_offline

    [ "${NETWORK_MODE:-}" = dhcp ] ||
        fail "Unsupported network mode"

    : "${NETWORK_INTERFACE:?Network interface missing}"

    WAIT=0

    while [ ! -e "/sys/class/net/$NETWORK_INTERFACE" ]
    do
        [ "$WAIT" -lt 15 ] ||
            fail "Network interface unavailable after 15 seconds"

        /bin/busybox sleep 1
        WAIT=$((WAIT + 1))
    done

    log "Configuring network interface $NETWORK_INTERFACE"

    /bin/busybox timeout 45 \
        /usr/bin/ipconfig -t 30 -c dhcp "$NETWORK_INTERFACE" ||
        fail "Network configuration failed"

    log "Network configuration completed"
fi

WORK="$(mktemp -d /run/pi-restore.XXXXXXXX)"
mkdir "$WORK/nas"

log "Mounting NAS read-only"

mount.nfs -n \
    -o "ro,nosuid,nodev,noexec,vers=$NFS_VERSION,proto=tcp,soft,timeo=30,retrans=2" \
    "$BACKUP_TARGET" "$WORK/nas" ||
    fail "NAS mount failed"

MOUNTED=1
BACKUP_DIR="$WORK/nas/backup-$BACKUP_ID"

[ -f "$BACKUP_DIR/SHA256SUMS" ] ||
    fail "Checksum manifest missing"

PIN="$(sha256sum "$BACKUP_DIR/SHA256SUMS" | awk '{print $1}')"

if [ "$MODE" != plan ]; then
    [ "$PIN" = "$EXPECTED_PIN" ] ||
        fail "Backup differs from approved restore plan"

    echo "RESTORE_PIN_CHECK=PASS"
fi

verify_raspberry_backup \
    "$BACKUP_DIR" "$BACKUP_ID" "$HOSTNAME" \
    "$ROOT_DEVICE" "$BOOT_PARTITION" "$ROOT_PARTITION" ||
    fail "Backup validation failed"

sfdisk --dump "$ROOT_DEVICE" > "$WORK/disk.sfdisk"

cmp -s "$WORK/disk.sfdisk" "$BACKUP_DIR/disk.sfdisk" ||
    fail "Current partition layout differs from backup"

[ "$(blockdev --getss "$ROOT_DEVICE")" -eq 512 ] ||
    fail "Unexpected logical sector size"

HEADER_BYTES="$(stat -c %s "$BACKUP_DIR/disk-header.bin")"

[ "$HEADER_BYTES" -gt 0 ] &&
[ "$((HEADER_BYTES % 512))" -eq 0 ] ||
    fail "Invalid header size"

dd if="$ROOT_DEVICE" bs=512 \
    count="$((HEADER_BYTES / 512))" 2>/dev/null |
    cmp -s - "$BACKUP_DIR/disk-header.bin" ||
    fail "Existing disk header differs from backup"

echo "GEOMETRY_CHECK=PASS"
echo "DISK_HEADER_CHECK=PASS"

for PART in boot root
do
    log "Validating Partclone $PART image"

    if ! zstd -dc "$BACKUP_DIR/$PART.partclone.zst" |
        partclone.chkimg -s - -L "$WORK/$PART-check.log" \
            > "$WORK/$PART-output.log" 2>&1
    then
        tail -40 "$WORK/$PART-output.log"
        fail "Invalid Partclone image: $PART"
    fi

    echo "PARTCLONE_${PART}_CHECK=PASS"
done

[ "$(sha256sum "$BACKUP_DIR/SHA256SUMS" | awk '{print $1}')" = "$PIN" ] ||
    fail "Checksum manifest changed during validation"

echo "RESTORE_PIN_SHA256=$PIN"

if [ "$MODE" != restore ]; then
    echo "RESTORE_PREFLIGHT=PASS"
    echo "PHYSICAL_RESTORE=NOT_EXECUTED"
    exit 0
fi

assert_offline

for DEVICE in "$ROOT_DEVICE" "$ROOT_PARTITION" "$BOOT_PARTITION"
do
    [ "$(blockdev --getro "$DEVICE")" = 0 ] ||
        fail "Target is read-only: $DEVICE"
done

log "Starting authorized physical restoration"
echo "PHYSICAL_RESTORE=WRITING"

log "Restoring root EXT4 partition"

zstd -dc "$BACKUP_DIR/root.partclone.zst" |
    partclone.restore -s - -o "$ROOT_PARTITION" \
        -L "$WORK/root-restore.log" ||
    fail "Root restoration failed; recovery required"

sync

assert_offline

log "Restoring boot FAT32 partition"

zstd -dc "$BACKUP_DIR/boot.partclone.zst" |
    partclone.restore -s - -o "$BOOT_PARTITION" \
        -L "$WORK/boot-restore.log" ||
    fail "Boot restoration failed; recovery required"

sync

echo "PHYSICAL_RESTORE=COMPLETE"
echo "DISK_HEADER=UNCHANGED"
