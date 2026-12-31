#!/usr/bin/env bash
# Read-only adaptive restore planning interface.

set -Eeuo pipefail
export LC_ALL=C
export PYTHONDONTWRITEBYTECODE=1

die() {
    echo "ERROR: $*" >&2
    exit 1
}

[[ $# -eq 7 ]] ||
    die "Usage: $0 plan METADATA HEADER TARGET_BYTES ROOT_BYTES USED_BLOCKS WORKSPACE"

[[ "$1" == plan ]] ||
    die "Only read-only planning is currently enabled"

LIB="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

METADATA="$2"
HEADER="$3"
TARGET_BYTES="$4"
ROOT_BYTES="$5"
USED_BLOCKS="$6"
WORKSPACE="$7"

for INPUT in "$METADATA" "$HEADER"; do
    [[ -f "$INPUT" && ! -L "$INPUT" ]] ||
        die "Invalid metadata input: $INPUT"
done

[[ -d "$WORKSPACE" && -w "$WORKSPACE" ]] ||
    die "Invalid workspace"

echo "RESTORE_MODE=PLAN_ONLY"
echo "PHYSICAL_WRITE=DISABLED"
echo "ARCHIVE_VALIDATION=NOT_EXECUTED"

echo "[INFO] Calculating target geometry"

python3 -B "$LIB/adaptive-geometry.py" \
    --metadata "$METADATA" \
    --header "$HEADER" \
    --target-bytes "$TARGET_BYTES" \
    --root-bytes "$ROOT_BYTES"

echo "[INFO] Checking workspace capacity"

REQUIRED="$("$LIB/adaptive-workspace.sh" \
    estimate "$USED_BLOCKS" 4096)"

AVAILABLE="$(df -B1 --output=avail "$WORKSPACE" |
    tail -n 1 | tr -d '[:space:]')"

[[ "$AVAILABLE" =~ ^[0-9]{1,15}$ ]] ||
    die "Invalid available workspace capacity"

echo "WORKSPACE_REQUIRED_BYTES=$REQUIRED"
echo "WORKSPACE_AVAILABLE_BYTES=$AVAILABLE"
echo "USED_BLOCKS_SOURCE=CALLER_SUPPLIED"

if (( AVAILABLE < REQUIRED )); then
    echo "WORKSPACE_STATUS=INSUFFICIENT"
    echo "RESTORE_READY=NO"
    echo "PLAN_STATUS=COMPLETE"
    exit 3
fi

echo "WORKSPACE_STATUS=SUFFICIENT"
echo "RESTORE_READY=NO"
echo "PLAN_STATUS=COMPLETE"
