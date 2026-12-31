#!/usr/bin/env bash
# Restore a compressed Partclone image into a private sparse file.

set -Eeuo pipefail
export LC_ALL=C
umask 077

die() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ $# -eq 5 ]] || die \
    "Usage: $0 ARCHIVE OUTPUT SOURCE_BYTES SHA256 ROOT_UUID"

ARCHIVE="$1"
OUTPUT="$2"
SOURCE_BYTES="$3"
EXPECTED_SHA="$4"
EXPECTED_UUID="$5"

[[ -f "$ARCHIVE" && ! -L "$ARCHIVE" ]] ||
    die "Archive must be a regular non-symlink file"

[[ ! -e "$OUTPUT" && ! -L "$OUTPUT" ]] ||
    die "Output already exists"

[[ "$SOURCE_BYTES" =~ ^[1-9][0-9]{0,12}$ ]] ||
    die "Invalid source capacity"

(( SOURCE_BYTES % 4096 == 0 )) ||
    die "Source capacity is not block aligned"

[[ "$EXPECTED_SHA" =~ ^[a-f0-9]{64}$ ]] ||
    die "Invalid archive checksum"

[[ "$EXPECTED_UUID" =~ ^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$ ]] ||
    die "Invalid filesystem UUID"

ARCHIVE="$(realpath -e -- "$ARCHIVE")"
PARENT="$(realpath -e -- "$(dirname -- "$OUTPUT")")"
OUTPUT="$PARENT/$(basename -- "$OUTPUT")"

[[ -d "$PARENT" && -w "$PARENT" ]] ||
    die "Output directory is not writable"

exec 9<"$ARCHIVE"
flock -sn 9 || die "Archive is locked"

echo "[INFO] Verifying archive checksum"

printf '%s  %s\n' "$EXPECTED_SHA" "$ARCHIVE" |
    sha256sum -c -

echo "[INFO] Checking compressed stream"

zstd -t -- "$ARCHIVE"

echo "[INFO] Checking Partclone image integrity"

CHECK_LOG="$(mktemp "$PARENT/.adaptive-chkimg.XXXXXXXX.log")"

echo "PARTCLONE_CHECK_LOG=$CHECK_LOG"

zstd -dc -- "$ARCHIVE" |
    partclone.chkimg -s - -L "$CHECK_LOG"

FREE_BYTES="$(df -B1 --output=avail "$PARENT" |
    tail -n 1 | tr -d '[:space:]')"

[[ "$FREE_BYTES" =~ ^[0-9]+$ ]] ||
    die "Cannot determine available storage"

(( FREE_BYTES >= 5368709120 )) ||
    die "At least 5 GiB of free workspace is required"

STAGE="$(mktemp -d "$PARENT/.adaptive-prepare.XXXXXXXX")"
IMAGE="$STAGE/root.img"
LOOP=""

cleanup() {
    local rc=$?
    trap - EXIT
    set +e

    if [[ -n "$LOOP" ]]; then
        if ! sudo -n losetup -d "$LOOP"; then
            echo "ERROR: Loop cleanup failed: $LOOP" >&2
            echo "Retained workspace: $STAGE" >&2
            exit 1
        fi

        if [[ -n "$(sudo -n losetup -j "$IMAGE")" ]]; then
            echo "ERROR: Image still attached: $IMAGE" >&2
            exit 1
        fi
    fi

    rm -f -- "$IMAGE"
    rmdir -- "$STAGE" || rc=1
    exit "$rc"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "[INFO] Allocating private sparse image"

truncate -s "$SOURCE_BYTES" "$IMAGE"

LOOP="$(sudo -n losetup --find --show "$IMAGE")"

[[ "$LOOP" =~ ^/dev/loop[0-9]+$ ]] ||
    die "Unexpected loop device"

[[ "$(sudo -n losetup -n -O BACK-FILE "$LOOP")" == "$IMAGE" ]] ||
    die "Loop backing file mismatch"

[[ "$(sudo -n blockdev --getsize64 "$LOOP")" == "$SOURCE_BYTES" ]] ||
    die "Loop capacity mismatch"

[[ "$(sudo -n blockdev --getro "$LOOP")" == 0 ]] ||
    die "Loop device is read-only"

if findmnt -rn -S "$LOOP" >/dev/null; then
    die "Loop device is mounted"
fi

echo "LOOP_DEVICE=$LOOP"
echo "BACKING_FILE=$IMAGE"
echo "SOURCE_BYTES=$SOURCE_BYTES"

echo "[INFO] Restoring Partclone stream"

zstd -dc -- "$ARCHIVE" |
    sudo -n partclone.restore \
        -s - \
        --overwrite "$LOOP" \
        -L "$STAGE.partclone-restore.log"

sudo -n blockdev --flushbufs "$LOOP"
sudo -n losetup -d "$LOOP"
LOOP=""

[[ -z "$(sudo -n losetup -j "$IMAGE")" ]] ||
    die "Image is still attached"

echo "[INFO] Verifying restored EXT4 image"

[[ "$(blkid -p -s TYPE -o value "$IMAGE")" == ext4 ]] ||
    die "Restored filesystem is not EXT4"

[[ "$(blkid -p -s UUID -o value "$IMAGE")" == "$EXPECTED_UUID" ]] ||
    die "Restored filesystem UUID mismatch"

[[ "$(stat -c %s "$IMAGE")" == "$SOURCE_BYTES" ]] ||
    die "Restored image capacity mismatch"

HEADER="$(dumpe2fs -h "$IMAGE" 2>/dev/null)"

BLOCK_SIZE="$(awk -F: '
    $1 == "Block size" {
        gsub(/[[:space:]]/, "", $2)
        print $2
    }
' <<< "$HEADER")"

BLOCK_COUNT="$(awk -F: '
    $1 == "Block count" {
        gsub(/[[:space:]]/, "", $2)
        print $2
    }
' <<< "$HEADER")"

[[ "$BLOCK_SIZE" == 4096 ]] ||
    die "Unsupported EXT4 block size"

[[ "$BLOCK_COUNT" =~ ^[1-9][0-9]*$ ]] ||
    die "Invalid EXT4 block count"

(( BLOCK_COUNT * BLOCK_SIZE <= SOURCE_BYTES )) ||
    die "Filesystem exceeds image capacity"

e2fsck -fn "$IMAGE"

echo "[INFO] Rechecking original archive"

printf '%s  %s\n' "$EXPECTED_SHA" "$ARCHIVE" |
    sha256sum -c -

sync -f "$IMAGE"

DIGEST="$(sha256sum "$IMAGE")"
DIGEST="${DIGEST%% *}"

ALLOCATED="$(stat -c %b "$IMAGE")"
ALLOCATED=$(( ALLOCATED * 512 ))

# Publish only after all checks have passed.
ln -T -- "$IMAGE" "$OUTPUT"

echo "ROOT_IMAGE=$OUTPUT"
echo "ROOT_BYTES=$SOURCE_BYTES"
echo "ROOT_ALLOCATED_BYTES=$ALLOCATED"
echo "ROOT_UUID=$EXPECTED_UUID"
echo "ROOT_SHA256=$DIGEST"
echo "PREPARE_STATUS=COMPLETE"
