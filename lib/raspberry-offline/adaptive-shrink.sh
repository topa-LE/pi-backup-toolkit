#!/usr/bin/env bash
# Shrink a private copy of a regular EXT4 filesystem image.

set -Eeuo pipefail
export LC_ALL=C
umask 077

die() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ $# -eq 3 ]] ||
    die "Usage: $0 SOURCE_IMAGE OUTPUT_IMAGE TARGET_BYTES"

SOURCE="$1"
OUTPUT="$2"
TARGET_BYTES="$3"

[[ -f "$SOURCE" && ! -L "$SOURCE" ]] ||
    die "Source must be a regular non-symlink file"

[[ ! -e "$OUTPUT" && ! -L "$OUTPUT" ]] ||
    die "Output already exists"

[[ "$TARGET_BYTES" =~ ^[1-9][0-9]{0,12}$ ]] ||
    die "Invalid target capacity"

SOURCE="$(realpath -e -- "$SOURCE")"
PARENT="$(realpath -e -- "$(dirname -- "$OUTPUT")")"
OUTPUT="$PARENT/$(basename -- "$OUTPUT")"

[[ -d "$PARENT" && -w "$PARENT" ]] ||
    die "Output directory is not writable"

exec 9<"$SOURCE"
flock -sn 9 || die "Source image is locked"

[[ "$(blkid -p -s TYPE -o value "$SOURCE")" == ext4 ]] ||
    die "Source filesystem is not EXT4"

ORIGINAL_UUID="$(blkid -p -s UUID -o value "$SOURCE")"
[[ -n "$ORIGINAL_UUID" ]] || die "Missing filesystem UUID"

SOURCE_BYTES="$(stat -c %s -- "$SOURCE")"

(( TARGET_BYTES < SOURCE_BYTES )) ||
    die "Target must be smaller than source"

(( TARGET_BYTES % 4096 == 0 )) ||
    die "Target is not 4096-byte aligned"

STAGE="$(mktemp -d "$PARENT/.adaptive-shrink.XXXXXXXX")"
IMAGE="$STAGE/root.img"

cleanup() {
    local rc=$?
    trap - EXIT
    rm -f -- "$IMAGE"
    rmdir -- "$STAGE" || true
    exit "$rc"
}

trap cleanup EXIT

echo "[INFO] Creating private sparse working image"

cp --reflink=auto --sparse=always -- "$SOURCE" "$IMAGE"
chmod 0600 "$IMAGE"

echo "[INFO] Checking original filesystem"

RC=0
e2fsck -fp "$IMAGE" || RC=$?

(( RC == 0 || RC == 1 )) ||
    die "Initial filesystem check failed: $RC"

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

[[ "$BLOCK_SIZE" =~ ^[0-9]+$ ]] ||
    die "Invalid filesystem block size"

[[ "$BLOCK_COUNT" =~ ^[0-9]+$ ]] ||
    die "Invalid filesystem block count"

(( BLOCK_SIZE == 4096 )) ||
    die "Only 4096-byte EXT4 blocks are supported"

(( BLOCK_COUNT * BLOCK_SIZE <= SOURCE_BYTES )) ||
    die "Source filesystem exceeds image capacity"

MINIMUM_OUTPUT="$(resize2fs -P "$IMAGE")"

MINIMUM_BLOCKS="$(awk '
    /Estimated minimum size of the filesystem:/ {
        print $NF
    }
' <<< "$MINIMUM_OUTPUT")"

[[ "$MINIMUM_BLOCKS" =~ ^[1-9][0-9]*$ ]] ||
    die "Cannot determine minimum filesystem size"

TARGET_BLOCKS=$(( TARGET_BYTES / BLOCK_SIZE ))

echo "SOURCE_BYTES=$SOURCE_BYTES"
echo "BLOCK_SIZE=$BLOCK_SIZE"
echo "MINIMUM_BLOCKS=$MINIMUM_BLOCKS"
echo "TARGET_BLOCKS=$TARGET_BLOCKS"

(( TARGET_BLOCKS < BLOCK_COUNT )) ||
    die "Target does not shrink the filesystem"

(( TARGET_BLOCKS >= MINIMUM_BLOCKS )) ||
    die "Target is below estimated minimum capacity"

echo "[INFO] Resizing EXT4 filesystem"

resize2fs -p "$IMAGE" "$TARGET_BLOCKS"

ACTUAL_BLOCKS="$(dumpe2fs -h "$IMAGE" 2>/dev/null |
    awk -F: '
        $1 == "Block count" {
            gsub(/[[:space:]]/, "", $2)
            print $2
        }
    ')"

[[ "$ACTUAL_BLOCKS" == "$TARGET_BLOCKS" ]] ||
    die "Resized filesystem geometry mismatch"

echo "[INFO] Truncating image to verified filesystem size"

truncate -s "$TARGET_BYTES" "$IMAGE"

echo "[INFO] Performing final read-only filesystem check"

e2fsck -fn "$IMAGE"

[[ "$(stat -c %s -- "$IMAGE")" == "$TARGET_BYTES" ]] ||
    die "Final image capacity mismatch"

[[ "$(blkid -p -s UUID -o value "$IMAGE")" == "$ORIGINAL_UUID" ]] ||
    die "Filesystem UUID changed"

sync -f "$IMAGE"

DIGEST="$(sha256sum "$IMAGE")"
DIGEST="${DIGEST%% *}"

# Publish without overwriting an existing file or symlink.
ln -T -- "$IMAGE" "$OUTPUT"

echo "ROOT_IMAGE=$OUTPUT"
echo "ROOT_BYTES=$TARGET_BYTES"
echo "ROOT_UUID=$ORIGINAL_UUID"
echo "ROOT_SHA256=$DIGEST"
echo "SHRINK_STATUS=COMPLETE"
