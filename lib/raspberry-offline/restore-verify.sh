#!/bin/sh
#
# Pi Backup Toolkit
# Read-only Raspberry Pi backup validation.
# Compatible with POSIX shell and BusyBox ash.
#

verify_raspberry_backup()
(
    set -eu
    export LC_ALL=C

    reject()
    {
        printf 'ERROR: %s\n' "$*" >&2
        exit 1
    }

    [ "$#" -eq 6 ] ||
        reject "Invalid verifier arguments"

    DIR="$1"
    ID="$2"
    HOST="$3"
    DISK="$4"
    BOOT="$5"
    ROOT="$6"

    case "$ID" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9])
            ;;
        *)
            reject "Invalid backup ID"
            ;;
    esac

    [ -d "$DIR" ] && [ ! -L "$DIR" ] ||
        reject "Invalid backup directory"

    [ ! -e "$DIR/INCOMPLETE" ] &&
        [ ! -L "$DIR/INCOMPLETE" ] ||
        reject "Backup marked incomplete"

    for FILE in \
        disk.sfdisk disk.json disk-header.bin \
        blkid.txt host.conf manifest.txt \
        boot.partclone.zst root.partclone.zst \
        SHA256SUMS BACKUP_COMPLETE
    do
        [ -f "$DIR/$FILE" ] &&
            [ ! -L "$DIR/$FILE" ] &&
            [ -s "$DIR/$FILE" ] ||
            reject "Missing or invalid file: $FILE"
    done

    cd "$DIR"

    printf 'STATUS=COMPLETE\nBACKUP_ID=%s\nHOSTNAME=%s\n' \
        "$ID" "$HOST" |
        cmp -s - BACKUP_COMPLETE ||
        reject "Completion marker mismatch"

    for ENTRY in \
        "FORMAT_VERSION=1" \
        "HOSTNAME=$HOST" \
        "ROOT_DEVICE=$DISK" \
        "BOOT_PARTITION=$BOOT" \
        "ROOT_PARTITION=$ROOT" \
        "BACKUP_ID=$ID"
    do
        COUNT="$(grep -Fxc "$ENTRY" manifest.txt || true)"

        [ "$COUNT" = 1 ] ||
            reject "Manifest identity mismatch: $ENTRY"
    done

    awk '
        BEGIN {
            expected["disk.sfdisk"] = 1
            expected["disk.json"] = 1
            expected["disk-header.bin"] = 1
            expected["blkid.txt"] = 1
            expected["host.conf"] = 1
            expected["manifest.txt"] = 1
            expected["boot.partclone.zst"] = 1
            expected["root.partclone.zst"] = 1
        }
        {
            digest = substr($0, 1, 64)
            separator = substr($0, 65, 2)
            name = substr($0, 67)

            if (length(digest) != 64 ||
                digest ~ /[^0-9a-f]/ ||
                separator != "  " ||
                !(name in expected) ||
                seen[name]++)
                invalid = 1
        }
        END {
            if (NR != 8 || invalid)
                exit 1

            for (name in expected)
                if (seen[name] != 1)
                    exit 1
        }
    ' SHA256SUMS ||
        reject "Unexpected checksum inventory"

    echo "[RUN] Verify eight backup checksums"

    sha256sum -c SHA256SUMS ||
        reject "Backup checksum mismatch"

    grep -Eq '^label:[[:space:]]*dos$' disk.sfdisk ||
        reject "Unsupported partition table"

    grep -Eq '^sector-size:[[:space:]]*512$' disk.sfdisk ||
        reject "Unsupported sector size"

    FIRST_START="$(
        awk -v boot="$BOOT" '
            $1 == boot && /start=/ {
                split($0, a, "start=")
                split(a[2], b, ",")
                gsub(/[[:space:]]/, "", b[1])
                print b[1]
            }
        ' disk.sfdisk
    )"

    case "$FIRST_START" in
        ""|*[!0-9]*)
            reject "Invalid first partition start"
            ;;
    esac

    [ "$FIRST_START" -gt 0 ] ||
        reject "Invalid reserved boot area"

    HEADER_BYTES=$((FIRST_START * 512))

    [ "$(stat -c %s disk-header.bin)" = "$HEADER_BYTES" ] ||
        reject "Disk header size mismatch"

    SIGNATURE="$(
        od -An -tx1 -j510 -N2 disk-header.bin |
        tr -d '[:space:]'
    )"

    [ "$SIGNATURE" = "55aa" ] ||
        reject "Missing MBR signature"

    MANIFEST_SHA256="$(sha256sum manifest.txt | awk '{print $1}')"

    echo "BACKUP_ID=$ID"
    echo "BACKUP_CHECKSUMS=8/8"
    echo "HEADER_BYTES=$HEADER_BYTES"
    echo "MANIFEST_SHA256=$MANIFEST_SHA256"
    echo "BACKUP_VALIDATION=PASS"
)

# RPI_PARTCLONE_VERIFY_V1
# Validate compressed images without writing to a block device.

verify_raspberry_images()
(
    set -eu
    set -o pipefail

    [ "$#" -eq 2 ] || exit 1

    IMAGE_DIR="$1"
    LOG_DIR="$2"

    [ -d "$LOG_DIR" ] || exit 1

    for IMAGE_TYPE in boot root
    do
        IMAGE="$IMAGE_DIR/$IMAGE_TYPE.partclone.zst"

        [ -f "$IMAGE" ] &&
            [ ! -L "$IMAGE" ] &&
            [ -s "$IMAGE" ] || exit 1

        echo "[RUN] Partclone validation: $IMAGE_TYPE"

        if ! zstd -dc "$IMAGE" |
            partclone.chkimg \
                -s - \
                -L "$LOG_DIR/partclone-$IMAGE_TYPE.log"
        then
            echo "ERROR: Invalid $IMAGE_TYPE image" >&2
            exit 1
        fi

        echo "[PASS] Partclone image: $IMAGE_TYPE"
    done

    echo "PARTCLONE_IMAGES=2/2"
)
