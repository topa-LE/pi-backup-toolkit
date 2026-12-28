#!/bin/sh
#
# Pi Backup Toolkit
# Offline ODROID-C2 Restore Engine
#
# Development stage: read-only restore preflight.
# Physical disk restoration is intentionally unavailable.

set -eu

PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
export LC_ALL=C
umask 077

CONF="/etc/odroid-backup/host.conf"
MOUNTED=0
AUTH_DIR=""

log()
{
    printf '[odroid-restore] %s\n' "$*"
}

die()
{
    log "ERROR: $*" >&2
    exit 1
}

cleanup()
{
    RC=$?
    trap - EXIT HUP INT TERM
    set +e

    if [ "$MOUNTED" -eq 1 ]; then
        if ! /bin/busybox timeout 20 umount "$BACKUP_MOUNT"; then
            log "ERROR: NFS unmount failed."
            RC=1
        fi
    fi

    if [ -n "$AUTH_DIR" ]; then
        case "$AUTH_DIR" in
            /run/odroid-restore-data.*)
                rm -rf -- "$AUTH_DIR" || RC=1
                ;;
            *)
                RC=1
                ;;
        esac
    fi

    exit "$RC"
}

trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

usage()
{
    echo "Usage: restore-engine.sh check BACKUP_ID"
    echo "Physical disk writes are disabled."
}

validate_backup_id()
{
    case "$1" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9])
            ;;
        *)
            die "Invalid backup identifier"
            ;;
    esac
}

load_config()
{
    [ "$(id -u)" -eq 0 ] || die "Root privileges required"
    [ -f "$CONF" ] || die "Host configuration missing"
    [ ! -L "$CONF" ] || die "Configuration is a symbolic link"
    [ "$(stat -c '%u:%a' "$CONF")" = "0:600" ] ||
        die "Unsafe configuration permissions"

    . "$CONF"

    : "${PLATFORM:?}"
    : "${HOSTNAME:?}"
    : "${ROOT_DEVICE:?}"
    : "${ROOT_PARTITION:?}"
    : "${ROOT_UUID:?}"
    : "${BACKUP_TARGET:?}"
    : "${BACKUP_MOUNT:?}"
    : "${NETWORK_INTERFACE:?}"
    : "${NETWORK_MODE:?}"
    : "${NFS_VERSION:?}"

    [ "$PLATFORM" = "odroid-c2" ] ||
        die "Unsupported platform"

    [ "$NETWORK_MODE" = "dhcp" ] ||
        die "Unsupported network mode"

    [ "$NFS_VERSION" = "4.2" ] ||
        die "Unsupported NFS version"

    [ "$BACKUP_MOUNT" = "/mnt/odroid-backup" ] ||
        die "Unexpected backup mountpoint"
}

check_environment()
{
    for CMD in awk cat tr stat grep sort cmp wc od \
        blockdev blkid sha256sum mount.nfs \
        ipconfig zstd partclone.chkimg
    do
        command -v "$CMD" >/dev/null 2>&1 ||
            die "Required command missing: $CMD"
    done

    [ -x /bin/busybox ] || die "BusyBox missing"

    /bin/busybox ash -c 'set -o pipefail' ||
        die "Shell does not support pipefail"

    set -o pipefail

    case "$(tr -d '\000' < /proc/device-tree/model)" in
        *ODROID-C2*) ;;
        *) die "Hardware model is not ODROID-C2" ;;
    esac

    DISK_NAME="${ROOT_DEVICE#/dev/}"
    PART_NAME="${ROOT_PARTITION#/dev/}"

    case "$DISK_NAME" in
        mmcblk[0-9]|mmcblk[0-9][0-9]) ;;
        *) die "Unsupported MMC device" ;;
    esac

    [ "$ROOT_DEVICE" = "/dev/$DISK_NAME" ] ||
        die "Invalid disk path"

    [ "$ROOT_PARTITION" = "/dev/${DISK_NAME}p1" ] ||
        die "Unsupported partition path"

    [ -b "$ROOT_DEVICE" ] || die "Target disk missing"
    [ -b "$ROOT_PARTITION" ] || die "Target partition missing"

    [ "$(cat "/sys/block/$DISK_NAME/device/type")" = "SD" ] ||
        die "Only SD media supported"

    [ ! -e "/dev/${DISK_NAME}boot0" ] ||
        die "Unsupported hardware boot area"

    [ ! -e "/dev/${DISK_NAME}boot1" ] ||
        die "Unsupported hardware boot area"

    PART_COUNT=0

    for ENTRY in /sys/block/"$DISK_NAME"/*/partition; do
        [ -f "$ENTRY" ] || continue
        PART_COUNT=$((PART_COUNT + 1))
    done

    [ "$PART_COUNT" -eq 1 ] ||
        die "Unsupported partition count"

    DISK_ID="$(cat "/sys/class/block/$DISK_NAME/dev")"
    PART_ID="$(cat "/sys/class/block/$PART_NAME/dev")"

    if awk -v disk="$DISK_ID" -v part="$PART_ID" '
        $3 == disk || $3 == part { found=1 }
        END { exit !found }
    ' /proc/self/mountinfo
    then
        die "Target disk or partition is mounted"
    fi

    if awk 'NR > 1 { found=1 } END { exit !found }' /proc/swaps
    then
        die "Active swap detected"
    fi

    [ "$(blockdev --getss "$ROOT_DEVICE")" = "512" ] ||
        die "Unsupported sector size"

    [ "$(blkid -s PTTYPE -o value "$ROOT_DEVICE")" = "dos" ] ||
        die "Unsupported current partition table"

    [ "$(blkid -s TYPE -o value "$ROOT_PARTITION")" = "ext4" ] ||
        die "Unsupported current filesystem"

    [ "$(blkid -s UUID -o value "$ROOT_PARTITION")" = "$ROOT_UUID" ] ||
        die "Target UUID does not match configuration"

    log "Offline SD target verified"
}

configure_network()
{
    /bin/busybox timeout 45 \
        ipconfig -t 30 -c dhcp "$NETWORK_INTERFACE" ||
        die "DHCP configuration failed"
}

mount_backup()
{
    [ ! -L "$BACKUP_MOUNT" ] ||
        die "Unsafe mountpoint"

    mkdir -p "$BACKUP_MOUNT"

    if awk -v target="$BACKUP_MOUNT" '
        $5 == target { found=1 }
        END { exit !found }
    ' /proc/self/mountinfo
    then
        die "Backup mountpoint already in use"
    fi

    /bin/busybox timeout 30 mount.nfs -n \
        -o "ro,hard,vers=${NFS_VERSION},proto=tcp,nosuid,nodev,noexec" \
        "$BACKUP_TARGET" "$BACKUP_MOUNT" ||
        die "Read-only NFS mount failed"

    MOUNTED=1

    awk -v target="$BACKUP_MOUNT" '
        $5 == target && $6 ~ /(^|,)ro(,|$)/ { found=1 }
        END { exit !found }
    ' /proc/self/mountinfo ||
        die "Read-only mount verification failed"

    log "NAS mounted read-only"
}

require_entry()
{
    FILE="$1"
    ENTRY="$2"

    [ "$(grep -Fxc "$ENTRY" "$FILE" || true)" -eq 1 ] ||
        die "Missing or duplicate entry: $ENTRY"
}

verify_backup()
{
    BACKUP_DIR="$BACKUP_MOUNT/backup-$BACKUP_ID"

    [ -d "$BACKUP_DIR" ] || die "Backup directory missing"
    [ ! -L "$BACKUP_DIR" ] || die "Unsafe backup directory"

    [ ! -e "$BACKUP_DIR/INCOMPLETE" ] ||
        die "Backup marked incomplete"

    for FILE in disk.sfdisk disk.json disk-header.bin \
        blkid.txt host.conf manifest.txt root.partclone.zst \
        SHA256SUMS BACKUP_COMPLETE
    do
        [ -f "$BACKUP_DIR/$FILE" ] ||
            die "Missing backup file: $FILE"

        [ ! -L "$BACKUP_DIR/$FILE" ] ||
            die "Symbolic link rejected: $FILE"

        [ -s "$BACKUP_DIR/$FILE" ] ||
            die "Empty backup file: $FILE"
    done

    require_entry "$BACKUP_DIR/BACKUP_COMPLETE" "STATUS=COMPLETE"
    require_entry "$BACKUP_DIR/BACKUP_COMPLETE" "BACKUP_ID=$BACKUP_ID"
    require_entry "$BACKUP_DIR/BACKUP_COMPLETE" "HOSTNAME=$HOSTNAME"

    awk '
        BEGIN {
            allowed["disk.sfdisk"]=1
            allowed["disk.json"]=1
            allowed["disk-header.bin"]=1
            allowed["blkid.txt"]=1
            allowed["host.conf"]=1
            allowed["manifest.txt"]=1
            allowed["root.partclone.zst"]=1
        }
        NF != 2 || length($1) != 64 ||
            $1 ~ /[^0-9a-f]/ || !($2 in allowed) {
            bad=1
        }
        { seen[$2]++ }
        END {
            for (file in allowed)
                if (seen[file] != 1) bad=1
            exit (bad || NR != 7)
        }
    ' "$BACKUP_DIR/SHA256SUMS" ||
        die "Invalid checksum manifest"

    (
        cd "$BACKUP_DIR"
        sha256sum -c SHA256SUMS
    ) || die "Backup checksum verification failed"

    log "All seven backup checksums verified"
}

check_backup_identity()
{
    MANIFEST="$BACKUP_DIR/manifest.txt"

    for ENTRY in \
        "FORMAT_VERSION=2" \
        "PLATFORM=odroid-c2" \
        "STORAGE_TYPE=sd" \
        "PARTITION_LAYOUT=single-ext4" \
        "HOSTNAME=$HOSTNAME" \
        "ROOT_UUID=$ROOT_UUID" \
        "ROOT_DEVICE=$ROOT_DEVICE" \
        "ROOT_PARTITION=$ROOT_PARTITION" \
        "BACKUP_ID=$BACKUP_ID"
    do
        require_entry "$MANIFEST" "$ENTRY"
    done

    log "Backup identity verified"
}

check_target_capacity()
{
    TABLE="$BACKUP_DIR/disk.sfdisk"

    require_entry "$TABLE" "label: dos"
    require_entry "$TABLE" "unit: sectors"
    require_entry "$TABLE" "sector-size: 512"

    LAYOUT="$(awk -v partition="$ROOT_PARTITION" '
        /start[[:space:]]*=/ {
            count++
            line=$0
            split(line, fields, ":")
            name=fields[1]
            gsub(/[[:space:]]/, "", name)
            if (name != partition) bad=1

            n=split(fields[2], values, ",")
            for (i=1; i<=n; i++) {
                gsub(/[[:space:]]/, "", values[i])
                split(values[i], pair, "=")
                if (pair[1] == "start") start=pair[2]
                if (pair[1] == "size") size=pair[2]
                if (pair[1] == "type") type=pair[2]
            }
        }
        END {
            if (bad || count != 1 ||
                start !~ /^[0-9]+$/ ||
                size !~ /^[0-9]+$/ ||
                start <= 0 || size <= 0 ||
                start > 4294967295 ||
                size > 4294967295 ||
                start + size > 4294967296 ||
                type != "83") exit 1
            printf "%.0f %.0f\n", start, size
        }
    ' "$TABLE")" || die "Invalid backup partition layout"

    START="${LAYOUT%% *}"
    SECTORS="${LAYOUT#* }"

    HEADER_BYTES=$((START * 512))
    REQUIRED_BYTES=$(((START + SECTORS) * 512))

    [ "$HEADER_BYTES" -eq "$(wc -c < "$BACKUP_DIR/disk-header.bin")" ] ||
        die "Reserved disk area size mismatch"

    require_entry "$BACKUP_DIR/manifest.txt" \
        "DISK_HEADER_BYTES=$HEADER_BYTES"

    TARGET_BYTES="$(blockdev --getsize64 "$ROOT_DEVICE")"

    [ "$TARGET_BYTES" -ge "$REQUIRED_BYTES" ] ||
        die "Target disk is too small"

    log "Reserved disk area: $HEADER_BYTES bytes"
    log "Required disk capacity: $REQUIRED_BYTES bytes"
    log "Available disk capacity: $TARGET_BYTES bytes"
}

# ODROID_MBR_VALIDATION_V1
verify_mbr_header()
{
    HEADER="${1:-$BACKUP_DIR/disk-header.bin}"

    LABEL_ID="$(awk '
        /^label-id:/ {
            count++
            value=$2
        }
        END {
            if (count != 1) exit 1
            print value
        }
    ' "$BACKUP_DIR/disk.sfdisk")" ||
        die "Missing or duplicate MBR disk identifier"

    case "$LABEL_ID" in
        0x????????) ;;
        *) die "Invalid MBR disk identifier" ;;
    esac

    HEX_ID="${LABEL_ID#0x}"

    case "$HEX_ID" in
        *[!0-9a-fA-F]*)
            die "Invalid hexadecimal disk identifier"
            ;;
    esac

    EXPECTED_ID="$((0x$HEX_ID))"

    MBR_BYTES="$(od -An -v -tu1 -N512 "$HEADER")" ||
        die "Cannot read binary MBR"

    printf '%s\n' "$MBR_BYTES" |
        awk -v expected_start="$START" \
            -v expected_size="$SECTORS" \
            -v expected_id="$EXPECTED_ID" '
        function le32(offset) {
            return b[offset]+b[offset+1]*256+b[offset+2]*65536+b[offset+3]*16777216
        }
        function reject(message) {
            print "MBR validation: " message
            exit 1
        }
        {
            for (i=1; i<=NF; i++) {
                b[n++]=$i
            }
        }
        END {
            if (n != 512)
                reject("invalid sector length")

            if (b[510] != 85 || b[511] != 170)
                reject("invalid boot signature")

            if (le32(440) != expected_id)
                reject("disk identifier mismatch")

            if (b[446] != 0 && b[446] != 128)
                reject("invalid partition boot flag")

            if (b[450] != 131)
                reject("unsupported partition type")

            if (le32(454) != expected_start)
                reject("partition start mismatch")

            if (le32(458) != expected_size)
                reject("partition size mismatch")

            for (i=462; i<510; i++) {
                if (b[i] != 0)
                    reject("unexpected additional partition entry")
            }

            print "MBR validation: binary layout verified"
        }
    ' || die "Binary MBR validation failed"

    log "MBR signature, disk ID and partition layout verified"
}


verify_root_image()
{
    mkdir -p /var/log

    zstd -t "$BACKUP_DIR/root.partclone.zst" ||
        die "Zstandard integrity verification failed"

    zstd -dc "$BACKUP_DIR/root.partclone.zst" |
        partclone.chkimg -s - ||
        die "Partclone image verification failed"

    log "Root image integrity verified"
}

# ODROID_RESTORE_INTEGRITY_V1
# Bind the destructive restore to an explicitly authorized
# SHA256SUMS manifest and verify the actual input stream.

valid_sha256_digest()
{
    [ "$#" -eq 1 ] || return 1
    [ "${#1}" -eq 64 ] || return 1

    case "$1" in
        *[!0-9a-f]*) return 1 ;;
    esac

    return 0
}

pin_restore_manifest()
(
    [ "$#" -eq 3 ] || exit 1

    MANIFEST_SOURCE="$1"
    MANIFEST_EXPECTED="$2"
    MANIFEST_PINNED="$3"

    valid_sha256_digest "$MANIFEST_EXPECTED" || exit 1

    [ -f "$MANIFEST_SOURCE" ] || exit 1
    [ ! -L "$MANIFEST_SOURCE" ] || exit 1

    [ ! -e "$MANIFEST_PINNED" ] || exit 1
    [ ! -L "$MANIFEST_PINNED" ] || exit 1

    (
        umask 077
        set -C
        cat "$MANIFEST_SOURCE" > "$MANIFEST_PINNED"
    ) || exit 1

    ACTUAL="$(sha256sum "$MANIFEST_PINNED")" || exit 1
    ACTUAL="${ACTUAL%% *}"

    [ "$ACTUAL" = "$MANIFEST_EXPECTED" ] || exit 1

    awk '
        BEGIN {
            allowed["disk.sfdisk"]=1
            allowed["disk.json"]=1
            allowed["disk-header.bin"]=1
            allowed["blkid.txt"]=1
            allowed["host.conf"]=1
            allowed["manifest.txt"]=1
            allowed["root.partclone.zst"]=1
        }
        NF != 2 || length($1) != 64 ||
        $1 ~ /[^0-9a-f]/ || !($2 in allowed) {
            bad=1
        }
        { seen[$2]++ }
        END {
            for (file in allowed)
                if (seen[file] != 1) bad=1
            exit (bad || NR != 7)
        }
    ' "$MANIFEST_PINNED"
)

manifest_entry_digest()
(
    [ "$#" -eq 2 ] || exit 1

    VALUE="$(awk -v name="$2" '
        NF == 2 && $2 == name {
            count++
            value=$1
        }
        END {
            if (count != 1) exit 1
            print value
        }
    ' "$1")" || exit 1

    valid_sha256_digest "$VALUE" || exit 1

    printf '%s\n' "$VALUE"
)

verified_restore_stream()
(
    [ "$#" -eq 3 ] || exit 1

    STREAM_INPUT="$1"
    STREAM_EXPECTED="$2"
    STREAM_PARENT="$3"

    valid_sha256_digest "$STREAM_EXPECTED" || exit 1

    [ -f "$STREAM_INPUT" ] || exit 1
    [ ! -L "$STREAM_INPUT" ] || exit 1
    [ -d "$STREAM_PARENT" ] || exit 1
    [ ! -L "$STREAM_PARENT" ] || exit 1

    exec 8< "$STREAM_INPUT" || exit 1

    STREAM_TMP="$(mktemp -d \
        "$STREAM_PARENT/.odroid-stream.XXXXXX")" || exit 1

    HASH_PID=""

    cleanup_stream()
    {
        STREAM_RC=$?
        trap - EXIT HUP INT TERM

        if [ -n "$HASH_PID" ]; then
            kill "$HASH_PID" 2>/dev/null || true
            wait "$HASH_PID" 2>/dev/null || true
        fi

        rm -rf -- "$STREAM_TMP" || STREAM_RC=1

        exit "$STREAM_RC"
    }

    trap cleanup_stream EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    mkfifo "$STREAM_TMP/data" || exit 1

    sha256sum < "$STREAM_TMP/data" \
        > "$STREAM_TMP/result" &

    HASH_PID=$!

    tee "$STREAM_TMP/data" <&8 || exit 1

    wait "$HASH_PID" || exit 1
    HASH_PID=""

    read -r STREAM_ACTUAL STREAM_REST \
        < "$STREAM_TMP/result" || exit 1

    if [ "$STREAM_ACTUAL" != "$STREAM_EXPECTED" ]; then
        echo "ERROR: Restore input stream checksum mismatch" >&2
        exit 1
    fi
)

# ODROID_PHYSICAL_RESTORE_V1
# Internal implementation. Not connected to the public CLI.
# The boot dispatcher must never continue normal boot after
# an interrupted or failed destructive restore.

validate_physical_geometry()
(
    [ "$#" -eq 4 ] || exit 1

    for NUMBER in "$@"
    do
        case "$NUMBER" in
            ''|*[!0-9]*) exit 1 ;;
        esac

        [ "${#NUMBER}" -le 10 ] || exit 1
        [ "$NUMBER" -gt 0 ] || exit 1
        [ "$NUMBER" -le 4294967295 ] || exit 1
    done

    [ "$1" -eq "$3" ] || exit 1
    [ "$2" -eq "$4" ] || exit 1
    [ "$(($1 + $2))" -le 4294967296 ] || exit 1
)

check_physical_target_layout()
{
    [ -b "$ROOT_DEVICE" ] || die "Invalid target disk"
    [ -b "$ROOT_PARTITION" ] || die "Invalid target partition"

    [ ! -L "$ROOT_DEVICE" ] || die "Symlink disk rejected"
    [ ! -L "$ROOT_PARTITION" ] || die "Symlink partition rejected"

    CURRENT_START="$(cat "/sys/class/block/$PART_NAME/start")" ||
        die "Cannot determine current partition start"

    CURRENT_SECTORS="$(cat "/sys/class/block/$PART_NAME/size")" ||
        die "Cannot determine current partition size"

    validate_physical_geometry \
        "$START" "$SECTORS" \
        "$CURRENT_START" "$CURRENT_SECTORS" ||
        die "Physical target geometry does not match backup"

    [ "$(blockdev --getsize64 "$ROOT_PARTITION")" \
        -eq "$((SECTORS * 512))" ] ||
        die "Target partition capacity mismatch"

    [ "$(blockdev --getro "$ROOT_DEVICE")" = 0 ] ||
        die "Target disk is read-only"

    [ "$(blockdev --getro "$ROOT_PARTITION")" = 0 ] ||
        die "Target partition is read-only"

    for HOLDER in \
        /sys/class/block/"$DISK_NAME"/holders/* \
        /sys/class/block/"$PART_NAME"/holders/*
    do
        if [ -e "$HOLDER" ] || [ -L "$HOLDER" ]; then
            die "Active block device holder detected"
        fi
    done

    log "Exact physical target geometry verified"
}

restore_physical_target()
{
    [ "$#" -eq 1 ] ||
        die "Authorized manifest checksum required"

    EXPECTED_MANIFEST_SHA="$1"

    valid_sha256_digest "$EXPECTED_MANIFEST_SHA" ||
        die "Invalid authorized manifest checksum"

    # This function must only be invoked after complete
    # offline preflight and explicit destructive authorization.

    check_environment
    check_physical_target_layout

    for CMD in partclone.restore e2fsck dd sync awk \
        mktemp mkfifo tee sha256sum cat cmp
    do
        command -v "$CMD" >/dev/null 2>&1 ||
            die "Required restore command missing: $CMD"
    done

    [ -f "$BACKUP_DIR/disk-header.bin" ] ||
        die "Disk header missing"

    [ ! -L "$BACKUP_DIR/disk-header.bin" ] ||
        die "Unsafe disk header"

    [ -f "$BACKUP_DIR/root.partclone.zst" ] ||
        die "Root image missing"

    [ ! -L "$BACKUP_DIR/root.partclone.zst" ] ||
        die "Unsafe root image"

    verify_backup

    AUTH_DIR="$(mktemp -d /run/odroid-restore-data.XXXXXX)" ||
        die "Cannot create authorization workspace"

    PINNED_MANIFEST="$AUTH_DIR/SHA256SUMS"

    pin_restore_manifest \
        "$BACKUP_DIR/SHA256SUMS" \
        "$EXPECTED_MANIFEST_SHA" \
        "$PINNED_MANIFEST" ||
        die "Authorized backup manifest verification failed"

    (
        cd "$BACKUP_DIR" &&
        sha256sum -c "$PINNED_MANIFEST"
    ) || die "Authorized backup content verification failed"

    ROOT_SHA="$(manifest_entry_digest \
        "$PINNED_MANIFEST" root.partclone.zst)" ||
        die "Authorized root image digest missing"

    HEADER_SHA="$(manifest_entry_digest \
        "$PINNED_MANIFEST" disk-header.bin)" ||
        die "Authorized disk header digest missing"

    check_backup_identity
    check_target_capacity

    PINNED_HEADER="$AUTH_DIR/disk-header.bin"

    dd if="$BACKUP_DIR/disk-header.bin" \
        of="$PINNED_HEADER" \
        bs=512 count="$START" ||
        die "Cannot stage authorized disk header"

    [ "$(wc -c < "$PINNED_HEADER")" -eq "$HEADER_BYTES" ] ||
        die "Pinned disk header size mismatch"

    PINNED_HEADER_SHA="$(sha256sum "$PINNED_HEADER")" ||
        die "Cannot hash pinned disk header"

    [ "${PINNED_HEADER_SHA%% *}" = "$HEADER_SHA" ] ||
        die "Pinned disk header checksum mismatch"

    verify_mbr_header "$PINNED_HEADER"
    verify_root_image

    cmp -s "$PINNED_MANIFEST" "$BACKUP_DIR/SHA256SUMS" ||
        die "Backup manifest changed during verification"

    check_environment
    check_physical_target_layout

    log "Authorized backup manifest verified"

    log "Entering destructive restore phase"

    log "Restoring EXT4 root partition"

    verified_restore_stream \
        "$BACKUP_DIR/root.partclone.zst" \
        "$ROOT_SHA" "$AUTH_DIR" |
        zstd -dc |
        partclone.restore \
            -L /var/log/odroid-physical-restore.log \
            -s - -o "$ROOT_PARTITION" ||
        die "Physical root partition restoration failed"

    sync || die "Root partition synchronization failed"

    blockdev --flushbufs "$ROOT_PARTITION" ||
        die "Root partition flush failed"

    e2fsck -fn "$ROOT_PARTITION" ||
        die "Restored filesystem verification failed"

    ACTUAL_UUID="$(blkid -p -s UUID -o value "$ROOT_PARTITION")" ||
        die "Cannot determine restored filesystem UUID"

    [ "$ACTUAL_UUID" = "$ROOT_UUID" ] ||
        die "Restored filesystem UUID mismatch"

    log "Restored EXT4 filesystem and UUID verified"

    check_environment
    check_physical_target_layout

    log "Restoring reserved boot area and binary MBR"

    dd if="$PINNED_HEADER" \
        of="$ROOT_DEVICE" \
        bs=512 count="$START" \
        conv=notrunc ||
        die "Physical boot area restoration failed"

    sync || die "Boot area synchronization failed"

    blockdev --flushbufs "$ROOT_DEVICE" ||
        die "Target disk flush failed"

    ACTUAL_HEADER_SHA="$(
        dd if="$ROOT_DEVICE" bs=512 count="$START" |
            sha256sum |
            awk '{print $1}'
    )" || die "Cannot verify restored boot area"

    [ "$ACTUAL_HEADER_SHA" = "$HEADER_SHA" ] ||
        die "Restored boot area checksum mismatch"

    log "Physical boot area checksum verified"
    log "Physical restore write phase completed"
}

# ODROID_IMAGE_RESTORE_V1
# Internal regular-file restore for development validation.
# This function is not connected to the production CLI.

restore_regular_image()
(
    set -eu
    set -o pipefail
    umask 077

    INPUT="$1"
    OUTPUT="$2"
    EXPECTED_ROOT_BYTES="$3"
    EXPECTED_HEADER_BYTES="$4"
    EXPECTED_UUID="$5"

    [ -d "$INPUT" ] || die "Backup directory missing"
    [ ! -L "$INPUT" ] || die "Unsafe backup directory"

    [ -d "$OUTPUT" ] || die "Output directory missing"
    [ ! -L "$OUTPUT" ] || die "Unsafe output directory"

    [ "$(stat -c '%u:%a' "$OUTPUT")" = "$(id -u):700" ] ||
        die "Unsafe output directory permissions"

    [ -z "$(ls -A "$OUTPUT")" ] ||
        die "Output directory is not empty"

    for NAME in disk-header.bin root.partclone.zst
    do
        [ -f "$INPUT/$NAME" ] ||
            die "Backup file missing: $NAME"

        [ ! -L "$INPUT/$NAME" ] ||
            die "Unsafe backup file: $NAME"
    done

    case "$EXPECTED_ROOT_BYTES" in
        ''|*[!0-9]*) die "Invalid root size" ;;
    esac

    case "$EXPECTED_HEADER_BYTES" in
        ''|*[!0-9]*) die "Invalid header size" ;;
    esac

    [ "$EXPECTED_ROOT_BYTES" -gt 0 ] ||
        die "Invalid root capacity"

    [ "$EXPECTED_HEADER_BYTES" -ge 512 ] ||
        die "Invalid header capacity"

    [ "$(stat -c %s "$INPUT/disk-header.bin")" \
        -eq "$EXPECTED_HEADER_BYTES" ] ||
        die "Header size mismatch"

    ROOT_IMAGE="$OUTPUT/root.ext4"
    DISK_IMAGE="$OUTPUT/disk.img"

    log "Validating compressed root image"

    zstd -t "$INPUT/root.partclone.zst" ||
        die "Zstandard verification failed"

    zstd -dc "$INPUT/root.partclone.zst" |
        partclone.chkimg \
            -L "$OUTPUT/partclone-check.internal.log" \
            -s - ||
        die "Partclone verification failed"

    log "Restoring root filesystem to regular file"

    zstd -dc "$INPUT/root.partclone.zst" |
        partclone.restore --restore_raw_file \
            -L "$OUTPUT/partclone-restore.internal.log" \
            -s - -o "$ROOT_IMAGE" ||
        die "Partclone restore failed"

    [ -f "$ROOT_IMAGE" ] ||
        die "Restored image missing"

    [ ! -L "$ROOT_IMAGE" ] ||
        die "Unsafe restored image"

    [ ! -b "$ROOT_IMAGE" ] ||
        die "Block device output rejected"

    [ "$(stat -c %s "$ROOT_IMAGE")" \
        -le "$EXPECTED_ROOT_BYTES" ] ||
        die "Restored image exceeds partition capacity"

    truncate -s "$EXPECTED_ROOT_BYTES" "$ROOT_IMAGE"

    e2fsck -fn "$ROOT_IMAGE" ||
        die "Restored filesystem verification failed"

    ACTUAL_UUID="$(blkid -p -s UUID -o value "$ROOT_IMAGE")"

    [ "$ACTUAL_UUID" = "$EXPECTED_UUID" ] ||
        die "Restored filesystem UUID mismatch"

    log "Reconstructing complete disk image"

    (
        set -C
        cat "$INPUT/disk-header.bin" "$ROOT_IMAGE" > "$DISK_IMAGE"
    ) || die "Disk image reconstruction failed"

    EXPECTED_DISK_BYTES=$((EXPECTED_HEADER_BYTES + EXPECTED_ROOT_BYTES))

    [ "$(stat -c %s "$DISK_IMAGE")" \
        -eq "$EXPECTED_DISK_BYTES" ] ||
        die "Reconstructed disk size mismatch"

    log "Regular-file restore complete"
)


# ODROID_AUTHORIZED_ENGINE_V1
# Consume a validated one-shot authorization record.

consume_physical_handoff()
(
    [ "$#" -eq 2 ] || exit 1

    AUTH="$(validate_physical_restore_request "$1" "$2")" ||
        exit 1

    rm -- "$1" || exit 1

    [ ! -e "$1" ] && [ ! -L "$1" ] || exit 1

    printf '%s\n' "$AUTH"
)

run_authorized_restore()
{
    [ "$(id -u)" -eq 0 ] ||
        die "Root privileges required"

    [ -f /init ] &&
    [ -x /scripts/local-premount/odroid_backup ] ||
        die "Physical restore requires initramfs execution"

    [ -d /run ] && [ ! -L /run ] ||
        die "Unsafe initramfs runtime directory"

    [ "$(stat -c '%u' /run)" = 0 ] ||
        die "Unexpected runtime directory owner"

    HANDOFF="/run/odroid-restore-authorized"
    REQUEST_LIB="/usr/lib/odroid-restore/restore-request.sh"

    [ -f "$REQUEST_LIB" ] && [ ! -L "$REQUEST_LIB" ] ||
        die "Authorization library unavailable"

    [ "$(stat -c '%u:%a:%h' "$REQUEST_LIB")" = "0:644:1" ] ||
        die "Unsafe authorization library"

    . "$REQUEST_LIB"

    AUTHORIZATION="$(validate_physical_restore_request "$HANDOFF" 0)" ||
        die "Valid physical restore authorization required"

    BACKUP_ID="${AUTHORIZATION%%:*}"
    EXPECTED_MANIFEST_SHA="${AUTHORIZATION#*:}"

    validate_backup_id "$BACKUP_ID"
    valid_sha256_digest "$EXPECTED_MANIFEST_SHA" ||
        die "Invalid authorized manifest digest"

    load_config
    check_environment

    CONSUMED_AUTH="$(consume_physical_handoff "$HANDOFF" 0)" ||
        die "Cannot consume physical restore authorization"

    [ "$CONSUMED_AUTH" = "$AUTHORIZATION" ] ||
        die "Physical restore authorization changed"

    configure_network
    mount_backup

    BACKUP_DIR="$BACKUP_MOUNT/backup-$BACKUP_ID"

    [ -d "$BACKUP_DIR" ] && [ ! -L "$BACKUP_DIR" ] ||
        die "Unsafe backup directory"

    for NAME in disk.sfdisk disk-header.bin manifest.txt
    do
        [ -f "$BACKUP_DIR/$NAME" ] &&
        [ ! -L "$BACKUP_DIR/$NAME" ] ||
            die "Unsafe backup component: $NAME"
    done

    check_target_capacity

    restore_physical_target "$EXPECTED_MANIFEST_SHA"

    log "Authorized physical restore completed"
}

case "${1:-}" in
    --help|-h)
        usage
        exit 0
        ;;

    check)
        [ "$#" -eq 2 ] || die "Expected exactly one backup ID"

        BACKUP_ID="$2"
        validate_backup_id "$BACKUP_ID"
        load_config
        check_environment
        configure_network
        mount_backup
        verify_backup
        check_backup_identity
        check_target_capacity
        verify_mbr_header
        verify_root_image

        log "Restore preflight complete"
        log "No physical disk writes performed"
        ;;

    apply-authorized)
        [ "$#" -eq 1 ] ||
            die "Unexpected authorized restore arguments"

        run_authorized_restore
        ;;

    restore|run|--start)
        die "Physical disk restoration is disabled"
        ;;

    *)
        usage >&2
        exit 64
        ;;
esac
