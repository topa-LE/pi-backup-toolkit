#!/usr/bin/env bash
# Estimate adaptive restore workspace requirements.
# This preflight estimate does not reserve filesystem space.

set -Eeuo pipefail
export LC_ALL=C

die() {
    echo "ERROR: $*" >&2
    exit 1
}

validate_uint() {
    [[ "$1" =~ ^(0|[1-9][0-9]{0,14})$ ]] ||
        die "Invalid numeric value: $1"
}

calculate_workspace() {
    local used_blocks="$1"
    local block_size="$2"
    local reserve="$3"

    validate_uint "$used_blocks"
    validate_uint "$block_size"
    validate_uint "$reserve"

    (( used_blocks > 0 && used_blocks <= 100000000000 )) ||
        die "Unsupported used block count"

    (( block_size == 4096 )) ||
        die "Only 4096-byte blocks are supported"

    (( reserve >= 1073741824 )) ||
        die "Reserve must be at least 1 GiB"

    local used_bytes=$(( used_blocks * block_size ))

    # Account for two working images plus 25 percent
    # additional allocation overhead and a free-space reserve.
    local working_bytes=$(( used_bytes * 2 ))
    local overhead=$(( (working_bytes + 3) / 4 ))
    local required=$(( working_bytes + overhead + reserve ))

    printf '%s\n' "$required"
}

[[ $# -ge 3 && $# -le 5 ]] ||
    die "Usage: $0 estimate BLOCKS BLOCK_SIZE [RESERVE] | check BLOCKS BLOCK_SIZE DIRECTORY [RESERVE]"

MODE="$1"
USED_BLOCKS="$2"
BLOCK_SIZE="$3"

case "$MODE" in
    estimate)
        [[ $# -eq 3 || $# -eq 4 ]] ||
            die "Invalid estimate arguments"

        RESERVE="${4:-5368709120}"

        calculate_workspace \
            "$USED_BLOCKS" "$BLOCK_SIZE" "$RESERVE"
        ;;

    check)
        [[ $# -eq 4 || $# -eq 5 ]] ||
            die "Invalid check arguments"

        DIRECTORY="$4"
        RESERVE="${5:-5368709120}"

        [[ -d "$DIRECTORY" && -w "$DIRECTORY" ]] ||
            die "Workspace directory is not writable"

        REQUIRED="$(calculate_workspace \
            "$USED_BLOCKS" "$BLOCK_SIZE" "$RESERVE")"

        AVAILABLE="$(df -B1 --output=avail "$DIRECTORY" |
            tail -n 1 | tr -d '[:space:]')"

        validate_uint "$AVAILABLE"

        echo "WORKSPACE_REQUIRED_BYTES=$REQUIRED"
        echo "WORKSPACE_AVAILABLE_BYTES=$AVAILABLE"
        echo "WORKSPACE_RESERVE_BYTES=$RESERVE"

        (( AVAILABLE >= REQUIRED )) ||
            die "Insufficient adaptive restore workspace"

        echo "WORKSPACE_STATUS=PASS"
        ;;

    *)
        die "Unknown operation: $MODE"
        ;;
esac
