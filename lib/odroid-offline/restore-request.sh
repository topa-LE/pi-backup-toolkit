#!/bin/sh
# ODROID-C2 restore request validation library.
# Validation only. No disk writes, mounts or reboot operations.
#
# Request format:
# RESTORE_V2:YYYYMMDD-HHMMSS
#
# Arguments:
#   $1 - request file
#   $2 - expected numeric owner UID
#
# Output:
#   Validated backup ID on standard output.

validate_restore_request()
(
    export LC_ALL=C

    [ "$#" -eq 2 ] || exit 1

    REQUEST="$1"
    OWNER="$2"

    case "$OWNER" in
        ''|*[!0-9]*) exit 1 ;;
    esac

    [ -f "$REQUEST" ] || exit 1
    [ ! -L "$REQUEST" ] || exit 1

    [ "$(stat -c '%u:%a:%h' "$REQUEST")" = \
        "$OWNER:600:1" ] || exit 1

    [ "$(wc -c < "$REQUEST" | tr -d '[:space:]')" = \
        "27" ] || exit 1

    IFS= read -r RECORD < "$REQUEST" || exit 1

    case "$RECORD" in
        RESTORE_V2:[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9])
            ;;
        *)
            exit 1
            ;;
    esac

    BACKUP_ID="${RECORD#RESTORE_V2:}"

    printf 'RESTORE_V2:%s\n' "$BACKUP_ID" |
        cmp -s - "$REQUEST" || exit 1

    printf '%s\n' "$BACKUP_ID"
)

# ODROID_PHYSICAL_AUTHORIZATION_V1
# Exact record:
# RESTORE_WRITE_V1:<backup-id>:<manifest-sha256>
# Validation only. No mounts, disk writes or reboot operations.

validate_physical_restore_request()
(
    export LC_ALL=C

    [ "$#" -eq 2 ] || exit 1

    REQUEST="$1"
    OWNER="$2"

    case "$OWNER" in
        ''|*[!0-9]*) exit 1 ;;
    esac

    [ -f "$REQUEST" ] || exit 1
    [ ! -L "$REQUEST" ] || exit 1

    [ "$(stat -c '%u:%a:%h' "$REQUEST")" = \
        "$OWNER:600:1" ] || exit 1

    [ "$(wc -c < "$REQUEST" | tr -d '[:space:]')" = \
        98 ] || exit 1

    IFS= read -r RECORD < "$REQUEST" || exit 1

    case "$RECORD" in
        RESTORE_WRITE_V1:*) ;;
        *) exit 1 ;;
    esac

    AUTH="${RECORD#RESTORE_WRITE_V1:}"
    BACKUP_ID="${AUTH%%:*}"
    DIGEST="${AUTH#*:}"

    case "$BACKUP_ID" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9])
            ;;
        *)
            exit 1
            ;;
    esac

    [ "${#DIGEST}" -eq 64 ] || exit 1

    case "$DIGEST" in
        *[!0-9a-f]*) exit 1 ;;
    esac

    printf 'RESTORE_WRITE_V1:%s:%s\n' \
        "$BACKUP_ID" "$DIGEST" |
        cmp -s - "$REQUEST" || exit 1

    printf '%s:%s\n' "$BACKUP_ID" "$DIGEST"
)

# ODROID_REQUEST_DISPATCH_V1
# Classify pending operations without modifying request files.
# Arguments: state directory, expected numeric owner UID.
# Output: NONE, BACKUP:<id>, RESTORE:<id>,
# or RESTORE_WRITE:<id>:<manifest-sha256>.
# Conflicting or invalid requests return a nonzero status.

classify_operation_request()
(
    export LC_ALL=C

    [ "$#" -eq 2 ] || exit 1

    STATE_DIR="$1"
    OWNER="$2"

    case "$OWNER" in
        ''|*[!0-9]*) exit 1 ;;
    esac

    [ ! -L "$STATE_DIR" ] || exit 1

    if [ ! -e "$STATE_DIR" ]; then
        printf '%s\n' NONE
        exit 0
    fi

    [ -d "$STATE_DIR" ] || exit 1

    [ "$(stat -c '%u:%a' "$STATE_DIR")" = \
        "$OWNER:700" ] || exit 1

    BACKUP="$STATE_DIR/request"
    RESTORE="$STATE_DIR/restore-request"

    HAS_BACKUP=0
    HAS_RESTORE=0

    if [ -e "$BACKUP" ] || [ -L "$BACKUP" ]; then
        HAS_BACKUP=1
    fi

    if [ -e "$RESTORE" ] || [ -L "$RESTORE" ]; then
        HAS_RESTORE=1
    fi

    if [ "$HAS_BACKUP" -eq 1 ] &&
       [ "$HAS_RESTORE" -eq 1 ]; then
        echo "Conflicting backup and restore requests" >&2
        exit 1
    fi

    if [ "$HAS_RESTORE" -eq 1 ]; then
        if ID="$(validate_restore_request "$RESTORE" "$OWNER")"; then
            printf 'RESTORE:%s\n' "$ID"
            exit 0
        fi

        if AUTH="$(validate_physical_restore_request "$RESTORE" "$OWNER")"; then
            printf 'RESTORE_WRITE:%s\n' "$AUTH"
            exit 0
        fi

        exit 1
    fi

    if [ "$HAS_BACKUP" -eq 1 ]; then
        [ -f "$BACKUP" ] || exit 1
        [ ! -L "$BACKUP" ] || exit 1

        [ "$(stat -c '%u:%a:%h' "$BACKUP")" = \
            "$OWNER:600:1" ] || exit 1

        [ "$(wc -c < "$BACKUP" | tr -d '[:space:]')" = \
            26 ] || exit 1

        IFS= read -r RECORD < "$BACKUP" || exit 1

        case "$RECORD" in
            BACKUP_V2:[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9])
                ;;
            *)
                exit 1
                ;;
        esac

        ID="${RECORD#BACKUP_V2:}"

        printf 'BACKUP_V2:%s\n' "$ID" |
            cmp -s - "$BACKUP" || exit 1

        printf 'BACKUP:%s\n' "$ID"
        exit 0
    fi

    printf '%s\n' NONE
)
