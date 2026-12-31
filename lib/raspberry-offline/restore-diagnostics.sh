#!/bin/sh
# Pi Backup Toolkit - Offline restore diagnostic result writer.
# The caller supplies a dedicated, trusted diagnostic directory.
# This component never mounts or writes to a block device.

set -eu
export LC_ALL=C
umask 077

fail()
{
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

[ "$#" -eq 7 ] ||
    fail "Usage: DIRECTORY HOST RUN_ID BACKUP_ID PIN STATUS RC"

DIR="$1"
HOST="$2"
RUN_ID="$3"
BACKUP_ID="$4"
PIN="$5"
STATUS="$6"
RC="$7"

case "$HOST" in
    ""|*[!a-zA-Z0-9-]*|-*|*-)
        fail "Invalid host name"
        ;;
esac

for ID in "$RUN_ID" "$BACKUP_ID"
do
    case "$ID" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9])
            ;;
        *)
            fail "Invalid identifier"
            ;;
    esac
done

[ "${#PIN}" -eq 64 ] ||
    fail "Invalid manifest digest"

case "$PIN" in
    *[!0-9a-f]*)
        fail "Invalid manifest digest"
        ;;
esac

case "$RC" in
    ""|*[!0-9]*)
        fail "Invalid return code"
        ;;
esac

[ "${#RC}" -le 3 ] &&
    [ "$RC" -le 255 ] ||
    fail "Invalid return code"

case "$STATUS" in
    PASS)
        [ "$RC" -eq 0 ] ||
            fail "PASS requires zero return code"
        ;;
    FAIL)
        [ "$RC" -ne 0 ] ||
            fail "FAIL requires nonzero return code"
        ;;
    *)
        fail "Invalid diagnostic status"
        ;;
esac

[ -d "$DIR" ] &&
    [ ! -L "$DIR" ] ||
    fail "Invalid diagnostic directory"

[ "${DIR##*/}" = restore-diagnostics ] ||
    fail "Dedicated restore-diagnostics directory required"

[ "$(stat -c %u "$DIR")" = "$(id -u)" ] ||
    fail "Unexpected diagnostic directory owner"

[ "$(stat -c %a "$DIR")" = 700 ] ||
    fail "Diagnostic directory must have mode 0700"

DIR="$(cd "$DIR" && pwd -P)"

case "$DIR/" in
    */backup-[0-9]*/*)
        fail "Diagnostic directory inside backup archive"
        ;;
esac

RESULT="$DIR/preflight-$HOST-$RUN_ID.result"

[ ! -e "$RESULT" ] &&
    [ ! -L "$RESULT" ] ||
    fail "Diagnostic result already exists"

TEMP=""

cleanup()
{
    if [ -n "$TEMP" ]; then
        rm -f "$TEMP"
    fi
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

TEMP="$(mktemp "$DIR/.preflight.XXXXXXXX")"

{
    printf 'FORMAT_VERSION=1\n'
    printf 'HOSTNAME=%s\n' "$HOST"
    printf 'RUN_ID=%s\n' "$RUN_ID"
    printf 'BACKUP_ID=%s\n' "$BACKUP_ID"
    printf 'RESTORE_PIN_SHA256=%s\n' "$PIN"
    printf 'RESTORE_PREFLIGHT_RESULT=%s\n' "$STATUS"
    printf 'ENGINE_EXIT_CODE=%s\n' "$RC"
    printf 'PHYSICAL_RESTORE=NOT_EXECUTED\n'
} > "$TEMP"

chmod 0600 "$TEMP"

# Publish without replacing an existing result.
ln "$TEMP" "$RESULT" ||
    fail "Unable to publish diagnostic result"

rm -f "$TEMP"
TEMP=""

sync

printf 'DIAGNOSTIC_RESULT=%s\n' "$RESULT"
