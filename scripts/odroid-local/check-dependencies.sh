#!/bin/bash
# Read-only prerequisite check for the ODROID-C2 installer.
export LC_ALL=C
set -Eeuo pipefail

CONFIG="${1:-$(dirname "$(readlink -f "$0")")/../../lib/odroid-offline/dependencies.conf}"

if [ ! -r "$CONFIG" ]; then
    echo "[FAIL] Dependency configuration not found: $CONFIG"
    exit 1
fi

source "$CONFIG"

FAIL=0

if [ "$(uname -m)" != aarch64 ]; then
    echo "[FAIL] Native ARM64 target required."
    exit 1
fi

MODEL_FILE="/proc/device-tree/model"

if [ ! -r "$MODEL_FILE" ]; then
    echo "[FAIL] Hardware model unavailable."
    exit 1
fi

MODEL="$(tr -d '\000' < "$MODEL_FILE")"

case "$MODEL" in
    *ODROID-C2*) ;;
    *)
        echo "[FAIL] Unsupported hardware: $MODEL"
        exit 1
        ;;
esac

echo "Hardware: $MODEL"
echo "Kernel: $(uname -r)"

for PACKAGE in $RUNTIME_PACKAGES $BUILD_PACKAGES; do
    STATUS="$(dpkg-query -W -f='${Status}' "$PACKAGE" 2>/dev/null || true)"

    if [ "$STATUS" = "install ok installed" ]; then
        echo "[PASS] Package: $PACKAGE"
    else
        echo "[FAIL] Missing package: $PACKAGE"
        FAIL=$((FAIL + 1))
    fi
done

for TOOL in \
    partclone.ext4 \
    partclone.chkimg \
    zstd \
    mount.nfs \
    busybox \
    mkinitramfs \
    lsinitramfs \
    sfdisk \
    blkid \
    blockdev \
    sha256sum \
    readelf \
    ldconfig
do
    if command -v "$TOOL" >/dev/null 2>&1; then
        echo "[PASS] Tool: $TOOL"
    else
        echo "[FAIL] Missing tool: $TOOL"
        FAIL=$((FAIL + 1))
    fi
done

GCC_RUNTIME="$(ldconfig -p | awk '
    $1 == "libgcc_s.so.1" && !found {
        print $NF
        found=1
    }
')"

if [ -n "$GCC_RUNTIME" ] && [ -f "$GCC_RUNTIME" ]; then
    if readelf -h "$GCC_RUNTIME" |
        grep -E 'Machine:.*AArch64' >/dev/null
    then
        echo "[PASS] ARM64 GCC runtime: $GCC_RUNTIME"
    else
        echo "[FAIL] GCC runtime architecture mismatch."
        FAIL=$((FAIL + 1))
    fi
else
    echo "[FAIL] GCC runtime library unavailable."
    FAIL=$((FAIL + 1))
fi

if busybox ash -c 'set -o pipefail; true'; then
    echo "[PASS] BusyBox ash pipefail support."
else
    echo "[FAIL] BusyBox ash pipefail unavailable."
    FAIL=$((FAIL + 1))
fi

if [ "$FAIL" -ne 0 ]; then
    echo "[FAIL] Dependency check: $FAIL issue(s)."
    exit 1
fi

echo "[PASS] ODROID-C2 backup dependencies available."
