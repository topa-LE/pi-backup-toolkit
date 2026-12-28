#!/bin/bash
# ODROID-C2 native offline backup installer entry.
# The current implementation provides read-only preflight.
export LC_ALL=C
set -Eeuo pipefail


usage() {
    echo "Usage: $0 --check"
    echo "       $0 --plan-packages"
    echo "       $0 --prepare-packages"
    echo "       $0 --generate-config NAS_EXPORT RETENTION"
    echo "       $0 --build-initramfs NAS_EXPORT RETENTION OUTPUT_DIR"
    echo "       $0 --check-package PACKAGE SHA256"
    echo "       $0 --activate-package PACKAGE SHA256"
    echo "       $0 --help"
    echo
    echo "Check native ODROID-C2 installation prerequisites."
    echo "--check and --plan-packages are read-only."
    echo "--prepare-packages installs missing dependencies."
}

case "${1:-}" in
    --help|-h)
        usage
        exit 0
        ;;
    --check|--plan-packages|--prepare-packages|--generate-config|--build-initramfs|--check-package|--activate-package)
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac

if [ "$1" = "--build-initramfs" ]; then
    EXPECTED_ARGS=4
elif [ "$1" = "--generate-config" ] || [ "$1" = "--check-package" ] || [ "$1" = "--activate-package" ]; then
    EXPECTED_ARGS=3
else
    EXPECTED_ARGS=1
fi

if [ "$#" -ne "$EXPECTED_ARGS" ]; then
    usage >&2
    exit 2
fi

if [ "$1" != "--check-package" ] && [ "$(id -u)" -ne 0 ]; then
    echo "[FAIL] Root privileges required."
    exit 1
fi

export PATH=/usr/sbin:/usr/bin:/sbin:/bin

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
LIB_DIR="$(readlink -f "$SCRIPT_DIR/../../lib/odroid-offline")"

if [ ! -r "$LIB_DIR/dependencies.conf" ]; then
    echo "[FAIL] Dependency configuration unavailable."
    exit 1
fi

if [ ! -r "$SCRIPT_DIR/check-dependencies.sh" ]; then
    echo "[FAIL] Dependency checker unavailable."
    exit 1
fi



install_missing_packages() (
    set -Eeuo pipefail

    local config="/etc/initramfs-tools/update-initramfs.conf"
    local work active rc

    test "$#" -gt 0
    test -f "$config"
    test ! -L "$config"

    exec 9>/run/odroid-backup.lock
    flock -n 9 || {
        echo "[FAIL] Another backup operation is active."
        exit 1
    }

    if [ -e /var/lib/odroid-backup/request ] ||
        [ -L /var/lib/odroid-backup/request ]
    then
        echo "[FAIL] Pending backup request."
        exit 1
    fi

    work="$(mktemp -d /var/tmp/odroid-package-install.XXXXXX)"
    chmod 0700 "$work"

    active="$(readlink -f /boot/initrd.img)"

    test -L /boot/initrd.img
    test -s "$active"

    cp -a "$config" "$work/update-initramfs.conf"
    cp -a /boot/initrd.img "$work/initrd.symlink"

    sha256sum \
        "$active" \
        /boot/boot.cmd \
        /boot/boot.scr \
        /boot/dietpiEnv.txt \
        /boot/Image \
        > "$work/boot.before.sha256"

    dpkg-query -W \
        -f='${binary:Package}\t${Version}\t${Status}\n' \
        > "$work/packages.before"

    cleanup_packages() {
        rc=$?
        trap - EXIT HUP INT TERM
        set +e

        if cp -a "$work/update-initramfs.conf" "$config" &&
            cmp -s "$work/update-initramfs.conf" "$config"
        then
            echo "[PASS] Original initramfs configuration restored."
        else
            echo "[FAIL] Restore configuration from $work"
            rc=1
        fi

        if ! sha256sum -c "$work/boot.before.sha256"; then
            echo "[FAIL] Boot files changed unexpectedly. Do not reboot."
            rc=1
        fi

        if [ "$(readlink -f /boot/initrd.img)" != "$active" ]; then
            echo "[FAIL] Active boot image changed. Do not reboot."
            rc=1
        fi

        dpkg-query -W \
            -f='${binary:Package}\t${Version}\t${Status}\n' \
            > "$work/packages.after"

        echo "Package installation evidence: $work"

        if [ "$rc" -ne 0 ]; then
            echo "[FAIL] Package installation incomplete."
            echo "Package changes are not automatically rolled back."
        fi

        exit "$rc"
    }

    trap cleanup_packages EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    printf '\nupdate_initramfs=no\n' >> "$config"

    echo "[INFO] Automatic initramfs updates temporarily disabled."

    local plan

    plan="$(apt-get -s --no-upgrade --no-remove \
        --no-install-recommends install "$@")"

    printf '%s\n' "$plan" > "$work/apt-plan.log"

    if grep -Eq '^Remv |^Inst [^ ]+ \[' "$work/apt-plan.log"; then
        echo "[FAIL] Package upgrade or removal detected."
        exit 1
    fi

    echo "[INFO] Installing missing packages only."

    DEBIAN_FRONTEND=noninteractive \
        apt-get -y --no-upgrade --no-remove \
        --no-install-recommends install "$@" \
        2>&1 | tee "$work/apt-install.log"

    bash "$SCRIPT_DIR/check-dependencies.sh" \
        "$LIB_DIR/dependencies.conf"

    echo "[PASS] Required package dependencies available."
)

prepare_packages() {
    local mode="$1"
    local package status simulation
    local -a missing=()

    test "$(uname -m)" = aarch64 || {
        echo "[FAIL] Native ARM64 target required."
        return 1
    }

    local model
    model="$(tr -d '\000' < /proc/device-tree/model)"

    case "$model" in
        *ODROID-C2*) ;;
        *)
            echo "[FAIL] Unsupported hardware: $model"
            return 1
            ;;
    esac

    source "$LIB_DIR/dependencies.conf"

    for package in $RUNTIME_PACKAGES $BUILD_PACKAGES; do
        if [[ ! "$package" =~ ^[a-z0-9][a-z0-9+.-]*$ ]]; then
            echo "[FAIL] Invalid package name: $package"
            return 1
        fi

        status="$(dpkg-query -W -f='${Status}' \
            "$package" 2>/dev/null || true)"

        if [ "$status" = "install ok installed" ]; then
            echo "[PASS] Installed: $package"
        else
            missing+=("$package")
            echo "[MISSING] $package"
        fi
    done

    if [ "${#missing[@]}" -eq 0 ]; then
        echo "[PASS] No package installation required."
        bash "$SCRIPT_DIR/check-dependencies.sh" \
            "$LIB_DIR/dependencies.conf"
        return
    fi

    simulation="$(apt-get -s --no-upgrade --no-remove \
        --no-install-recommends install "${missing[@]}")"

    printf '%s\n' "$simulation"

    if printf '%s\n' "$simulation" |
        grep -Eq '^Remv |^Inst [^ ]+ \['
    then
        echo "[FAIL] Package removal or upgrade detected."
        return 1
    fi

    echo "[PASS] APT simulation contains no upgrades or removals."

    if [ "$mode" = "--plan-packages" ]; then
        echo "[PASS] Read-only package plan completed."
        return 0
    fi

    install_missing_packages "${missing[@]}"
}

if [ "$1" = "--plan-packages" ] ||
    [ "$1" = "--prepare-packages" ]
then
    prepare_packages "$1"
    exit 0
fi


generate_host_config() {
    local nas_export="$1"
    local retention="$2"
    local model host partition parent disk uuid
    local nas_ip route interface ip_address

    if [[ ! "$nas_export" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}:/[a-zA-Z0-9_./-]+$ ]]; then
        echo "[FAIL] Expected an IPv4 NFS export." >&2
        return 1
    fi

    case "$nas_export" in
        */../*|*/..|*/./*|*/.|*//*)
            echo "[FAIL] Unsafe NFS export path." >&2
            return 1
            ;;
    esac

    nas_export="${nas_export%/}"

    if [[ ! "$retention" =~ ^[1-9][0-9]{0,2}$ ]]; then
        echo "[FAIL] Retention must be between 1 and 999." >&2
        return 1
    fi

    test "$(uname -m)" = aarch64

    model="$(tr -d '\000' < /proc/device-tree/model)"

    case "$model" in
        *ODROID-C2*) ;;
        *)
            echo "[FAIL] Unsupported hardware." >&2
            return 1
            ;;
    esac

    host="$(hostname)"

    [[ "$host" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]]

    partition="$(findmnt -n -o SOURCE /)"
    test "$(findmnt -n -o FSTYPE /)" = ext4

    parent="$(lsblk -ndo PKNAME "$partition")"
    disk="/dev/$parent"

    [[ "$disk" =~ ^/dev/mmcblk[0-9]+$ ]]
    test "$partition" = "${disk}p1"
    test -b "$disk"
    test -b "$partition"

    test "$(cat "/sys/class/block/$parent/device/type")" = SD
    test "$(lsblk -ndo PTTYPE "$disk")" = dos
    test "$(blockdev --getss "$disk")" -eq 512

    test ! -e "${disk}boot0"
    test ! -e "${disk}boot1"

    test "$(lsblk -nr -o TYPE "$disk" |
        awk '$1 == "part" {n++} END {print n+0}')" -eq 1

    uuid="$(blkid -s UUID -o value "$partition")"

    [[ "$uuid" =~ ^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$ ]]

    nas_ip="${nas_export%%:*}"

    route="$(ip -4 route get "$nas_ip")"

    interface="$(printf '%s\n' "$route" |
        awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1);exit}}')"

    ip_address="$(printf '%s\n' "$route" |
        awk '{for(i=1;i<NF;i++) if($i=="src"){print $(i+1);exit}}')"

    [[ "$interface" =~ ^[a-zA-Z0-9_-]+$ ]]
    test "$interface" != lo
    test -d "/sys/class/net/$interface"

    [[ "$ip_address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]

    printf '%s\n' \
        "PLATFORM=odroid-c2" \
        "HOSTNAME=$host" \
        "IP_ADDRESS=$ip_address" \
        "ROOT_DEVICE=$disk" \
        "ROOT_PARTITION=$partition" \
        "ROOT_UUID=$uuid" \
        "NETWORK_INTERFACE=$interface" \
        "NETWORK_MODE=dhcp" \
        "BACKUP_MOUNT=/mnt/odroid-backup" \
        "BACKUP_TARGET=$nas_export/$host" \
        "NFS_VERSION=4.2" \
        "RETENTION=$retention"
}

if [ "$1" = "--generate-config" ]; then
    generate_host_config "$2" "$3"
    exit 0
fi


build_native_initramfs() (
    set -Eeuo pipefail
    umask 077

    local nas_export="$1"
    local retention="$2"
    local output="$3"
    local kernel work conf image hook restore_hook root resolved
    local program entry

    test -d "$output"
    output="$(readlink -f "$output")"

    case "$output" in
        /boot|/boot/*|/opt/odroid-backup|/opt/odroid-backup/*)
            echo "[FAIL] Production paths are not build destinations."
            exit 1
            ;;
    esac

    bash "$0" --check

    kernel="$(uname -r)"

    [[ "$kernel" =~ ^[a-zA-Z0-9._+-]+$ ]]
    test -d "/lib/modules/$kernel"

    work="$(mktemp -d "$output/odroid-build.XXXXXX")"

    echo "Build workspace: $work"

    conf="$work/initramfs-conf"
    image="$work/odroid-backup-initramfs-$kernel.img"

    mkdir -p "$conf" "$work/source"

    generate_host_config "$nas_export" "$retention" \
        > "$work/source/host.conf"

    chmod 0600 "$work/source/host.conf"

    install -m 0755 \
        "$LIB_DIR/backup-engine.sh" \
        "$work/source/backup-engine.sh"

    install -m 0755 \
        "$LIB_DIR/restore-engine.sh" \
        "$work/source/restore-engine.sh"
    install -m 0644 "$LIB_DIR/restore-request.sh" "$work/source/restore-request.sh"

    cp -a /etc/initramfs-tools/. "$conf/"

    mkdir -p \
        "$conf/hooks" \
        "$conf/scripts/local-premount"

    hook="$conf/hooks/odroid_backup"

    # Use the proven hook with an isolated source directory.
    # The repository hook and installed production files remain unchanged.
    if [ "$(grep -c '^SOURCE_DIR=' \
        "$LIB_DIR/initramfs-tools/hooks/odroid_backup")" -ne 1 ]
    then
        echo "[FAIL] Unexpected hook source configuration."
        exit 1
    fi

    sed "s|^SOURCE_DIR=.*$|SOURCE_DIR=\"\$ODROID_BUILD_SOURCE\"|" \
        "$LIB_DIR/initramfs-tools/hooks/odroid_backup" \
        > "$hook"

    chmod 0755 "$hook"

    export ODROID_BUILD_SOURCE="$work/source"

    restore_hook="$conf/hooks/odroid_restore"

    install -m 0755 \
        "$LIB_DIR/initramfs-tools/hooks/odroid_restore" \
        "$restore_hook"

    export ODROID_RESTORE_SOURCE_DIR="$work/source"

    install -m 0755 \
        "$LIB_DIR/initramfs-tools/scripts/local-premount/odroid_backup" \
        "$conf/scripts/local-premount/odroid_backup"

    sh -n "$hook"
    sh -n "$restore_hook"
    sh -n "$conf/scripts/local-premount/odroid_backup"

    echo "[INFO] Building native initramfs for $kernel"

    mkinitramfs -d "$conf" -o "$image" "$kernel" \
        2>&1 | tee "$work/mkinitramfs.log"

    test -s "$image"

    lsinitramfs "$image" > "$work/archive-files.txt"

    for entry in \
        'libgcc_s\.so\.1$' \
        'scripts/local-premount/odroid_backup$' \
        'usr/lib/odroid-backup/backup-engine\.sh$' \
        'etc/odroid-backup/host\.conf$' \
        'usr/lib/odroid-restore/restore-engine\.sh$' \
        'usr/lib/odroid-restore/restore-request\.sh$'
    do
        grep -Eq "$entry" "$work/archive-files.txt"
        echo "[PASS] Archive entry: $entry"
    done

    unmkinitramfs "$image" "$work/extracted"

    root="$work/extracted"

    if [ -x "$root/main/bin/busybox" ]; then
        root="$root/main"
    fi

    test -x "$root/bin/busybox"

    cmp "$work/source/host.conf" \
        "$root/etc/odroid-backup/host.conf"

    cmp "$work/source/backup-engine.sh" \
        "$root/usr/lib/odroid-backup/backup-engine.sh"

    cmp "$work/source/restore-engine.sh" \
        "$root/usr/lib/odroid-restore/restore-engine.sh"

    cmp "$work/source/restore-request.sh" \
        "$root/usr/lib/odroid-restore/restore-request.sh"

    for program in \
        /usr/sbin/partclone.ext4 \
        /usr/sbin/partclone.chkimg \
        /usr/bin/zstd \
        /usr/sbin/sfdisk \
        /usr/sbin/blkid \
        /usr/sbin/blockdev \
        /usr/bin/sha256sum \
        /usr/sbin/mount.nfs \
        /usr/bin/ipconfig \
        /bin/busybox
    do
        resolved="$(chroot "$root" /bin/busybox \
            readlink -f "$program")"

        test -n "$resolved"
        test -x "$root$resolved"

        readelf -h "$root$resolved" \
            > "$work/readelf-current.log"

        grep -Eq 'Machine:.*AArch64' \
            "$work/readelf-current.log"

        echo "[PASS] Native ARM64 runtime: $program"
    done

    # BusyBox blockdev does not support --version.
    chroot "$root" /bin/busybox blockdev --help \
        > "$work/blockdev-help.log" 2>&1

    grep -Fq -- '--getss' "$work/blockdev-help.log"
    grep -Fq -- '--getsize64' "$work/blockdev-help.log"

    chroot "$root" /bin/busybox ash \
        -c 'set -o pipefail'

    local gcc_native gcc_archive

    gcc_native="$(ldconfig -p | awk '
        $1=="libgcc_s.so.1" && !found {
            print $NF
            found=1
        }
    ')"

    gcc_archive="$(find "$root" -type f \
        -name libgcc_s.so.1 -print -quit)"

    test -n "$gcc_native"
    test -n "$gcc_archive"

    cmp "$gcc_native" "$gcc_archive"

    echo "[PASS] Native GCC runtime matches archive."

    (
        cd "$work"
        sha256sum "$(basename "$image")" > image.sha256
        sha256sum -c image.sha256
    )

    printf '%s\n' \
        "KERNEL_VERSION=$kernel" \
        "IMAGE_NAME=$(basename "$image")" \
        "IMAGE_SHA256=$(sha256sum "$image" | awk '{print $1}')" \
        "IMAGE_BYTES=$(stat -c %s "$image")" \
        "BUILD_STATUS=archive-verified" \
        > "$work/build-result.conf"

    touch "$work/BUILD_COMPLETE"

    echo "[PASS] Native initramfs build completed."
    echo "Image: $image"
    echo "Result: $work/build-result.conf"
    echo "No boot activation performed."
)


# Validate a trusted installation package without modifying the host.
check_install_package() (
    set -Eeuo pipefail
    umask 077

    local package="$1"
    local expected="$2"
    local tmp kernel image digest bytes
    local entry count name

    test -f "$package"
    test ! -L "$package"
    [[ "$expected" =~ ^[a-f0-9]{64}$ ]]

    package="$(readlink -f "$package")"

    printf '%s  %s\n' "$expected" "$package" |
        sha256sum -c -

    tmp="$(mktemp -d)"
    trap 'rm -rf -- "$tmp"' EXIT

    tar -tzf "$package" > "$tmp/members"

    count=0

    while IFS= read -r entry; do
        case "$entry" in
            ./) continue ;;
            ./host.conf|./backup-engine.sh|./backup-local|\
            ./build-result.conf|./dependencies.conf|\
            ./package-manifest.json|./SHA256SUMS)
                ;;
            ./odroid-backup-initramfs-*.img)
                name="${entry#./}"
                [[ "$name" =~ ^odroid-backup-initramfs-[a-zA-Z0-9._+-]+\.img$ ]]
                ;;
            *)
                echo "[FAIL] Unexpected package member: $entry"
                exit 1
                ;;
        esac

        count=$((count + 1))
    done < "$tmp/members"

    test "$count" -eq 8

    test "$(sort -u "$tmp/members" | wc -l)" -eq \
        "$(wc -l < "$tmp/members")"

    mkdir "$tmp/package"

    tar -xzf "$package" \
        --no-same-owner --no-same-permissions \
        -C "$tmp/package"

    cd "$tmp/package"

    test "$(find . -maxdepth 1 -type f | wc -l)" -eq 8
    test "$(find . -mindepth 1 -maxdepth 1 ! -type f | wc -l)" -eq 0

    kernel="$(sed -n 's/^KERNEL_VERSION=//p' build-result.conf)"
    image="$(sed -n 's/^IMAGE_NAME=//p' build-result.conf)"
    digest="$(sed -n 's/^IMAGE_SHA256=//p' build-result.conf)"
    bytes="$(sed -n 's/^IMAGE_BYTES=//p' build-result.conf)"

    [[ "$kernel" =~ ^[a-zA-Z0-9._+-]+$ ]]
    [[ "$digest" =~ ^[a-f0-9]{64}$ ]]
    [[ "$bytes" =~ ^[0-9]+$ ]]

    test "$image" = "odroid-backup-initramfs-$kernel.img"
    test -f "$image"

    printf '%s\n' \
        "$image" \
        host.conf \
        backup-engine.sh \
        backup-local \
        build-result.conf \
        dependencies.conf \
        package-manifest.json |
        sort > "$tmp/expected-files"

    awk '
        NF != 2 || length($1) != 64 ||
        $1 ~ /[^0-9a-f]/ { exit 1 }
        { print $2 }
    ' SHA256SUMS | sort > "$tmp/checksum-files"

    cmp "$tmp/expected-files" "$tmp/checksum-files"

    sha256sum -c SHA256SUMS

    test "$(sha256sum "$image" | awk '{print $1}')" = "$digest"
    test "$(stat -c %s "$image")" = "$bytes"

    grep -Fxq 'PLATFORM=odroid-c2' host.conf
    grep -Fxq 'BUILD_STATUS=archive-verified' build-result.conf

    bash -n backup-local
    sh -n backup-engine.sh

    echo "[PASS] Package content and image verified."
    echo "===== PROPOSED RELEASE CONFIGURATION ====="

    printf '%s\n' \
        "KERNEL_VERSION=$kernel" \
        "IMAGE_PATH=/boot/odroid-backup-initramfs-$kernel-${digest:0:12}.img" \
        "IMAGE_SHA256=$digest"

    echo "PACKAGE_VALIDATION_COMPLETE"
    echo "No installation or boot activation performed."
)


# Activate a verified native package without rebooting.
activate_install_package() (
    set -Eeuo pipefail
    umask 077

    local package expected tmp work kernel digest image
    local old_link old_image new_name new_image boot_id
    local path relative changed=0 complete=0

    test "$(id -u)" -eq 0

    package="$(readlink -f "$1")"
    expected="$2"

    bash "$0" --check
    bash "$0" --check-package "$package" "$expected"

    exec 9>/run/odroid-backup.lock
    flock -n 9

    test ! -e /var/lib/odroid-backup/request
    test ! -L /var/lib/odroid-backup/request

    tmp="$(mktemp -d)"
    trap 'rm -rf -- "$tmp"' EXIT

    cp "$package" "$tmp/package.tar.gz"

    printf '%s  %s\n' "$expected" "$tmp/package.tar.gz" |
        sha256sum -c -

    mkdir "$tmp/content"
    tar -xzf "$tmp/package.tar.gz" \
        --no-same-owner --no-same-permissions \
        -C "$tmp/content"

    cd "$tmp/content"
    sha256sum -c SHA256SUMS

    kernel="$(sed -n 's/^KERNEL_VERSION=//p' build-result.conf)"
    digest="$(sed -n 's/^IMAGE_SHA256=//p' build-result.conf)"
    image="$(sed -n 's/^IMAGE_NAME=//p' build-result.conf)"

    test "$kernel" = "$(uname -r)"
    [[ "$digest" =~ ^[a-f0-9]{64}$ ]]
    test "$image" = "odroid-backup-initramfs-$kernel.img"

    grep -Fxq "HOSTNAME=$(hostname)" host.conf
    grep -Fxq "ROOT_PARTITION=$(findmnt -n -o SOURCE /)" host.conf

    grep -Fxq \
        "ROOT_UUID=$(blkid -s UUID -o value "$(findmnt -n -o SOURCE /)")" \
        host.conf

    new_name="odroid-backup-initramfs-$kernel-${digest:0:12}.img"
    new_image="/boot/$new_name"

    test -L /boot/initrd.img

    old_link="$(readlink /boot/initrd.img)"
    old_image="$(readlink -f /boot/initrd.img)"
    test -f "$old_image"

    case "$old_image" in
        /boot/*) ;;
        *) exit 1 ;;
    esac

    test ! -e "$new_image"
    test ! -L "$new_image"

    for path in /opt/odroid-backup /var/lib/odroid-backup; do
        test ! -L "$path"
        if [ -e "$path" ]; then
            test -d "$path"
            test "$(stat -c %u "$path")" -eq 0
        fi
    done

    boot_id="$(cat /proc/sys/kernel/random/boot_id)"

    mkdir -p /root/logs/pi-backup-toolkit

    work="$(mktemp -d \
        /root/logs/pi-backup-toolkit/activation.XXXXXX)"

    exec > >(tee -a "$work/activation.log") 2>&1

    mkdir -p "$work/backup"

    printf '%s\n' "$old_link" > "$work/backup/initrd.symlink"
    printf '%s\n' "$new_name" > "$work/backup/new-image.name"
    hostname > "$work/backup/hostname"

    sha256sum "$old_image" \
        /boot/boot.cmd /boot/boot.scr \
        /boot/dietpiEnv.txt /boot/Image \
        > "$work/backup/boot.sha256"

    : > "$work/backup/present-files"

    for path in \
        /opt/odroid-backup/host.conf \
        /opt/odroid-backup/release.conf \
        /opt/odroid-backup/backup-engine.sh \
        /usr/local/sbin/backup-local
    do
        test ! -L "$path"

        if [ -e "$path" ]; then
            test -f "$path"
            relative="${path#/}"

            mkdir -p "$work/backup/$(dirname "$relative")"
            cp -a "$path" "$work/backup/$relative"

            cmp "$path" "$work/backup/$relative"
            printf '%s\n' "$path" >> "$work/backup/present-files"
        fi
    done

    cat > "$work/rollback.sh" <<'ROLLBACK'
#!/bin/bash
export LC_ALL=C
umask 077
set -Eeuo pipefail

WORK="$(cd "$(dirname "$0")" && pwd)"
BACKUP="$WORK/backup"

test "$(id -u)" -eq 0
test "$(hostname)" = "$(cat "$BACKUP/hostname")"

if [ "${1:-}" != "--locked" ]; then
    exec 9>/run/odroid-backup.lock
    flock -n 9
fi

test ! -e /var/lib/odroid-backup/request
test ! -L /var/lib/odroid-backup/request

OLD="$(cat "$BACKUP/initrd.symlink")"
NEW="$(cat "$BACKUP/new-image.name")"

case "$(readlink /boot/initrd.img)" in
    "$OLD"|"$NEW") ;;
    *) echo "[FAIL] Unexpected boot link"; exit 1 ;;
esac

sha256sum -c "$BACKUP/boot.sha256"

LINK_DIR="$(mktemp -d /boot/.odroid-rollback.XXXXXX)"
trap 'rm -rf -- "$LINK_DIR"' EXIT

ln -s "$OLD" "$LINK_DIR/initrd.img"
mv -Tf "$LINK_DIR/initrd.img" /boot/initrd.img

for PATHNAME in \
    /opt/odroid-backup/host.conf \
    /opt/odroid-backup/release.conf \
    /opt/odroid-backup/backup-engine.sh \
    /usr/local/sbin/backup-local
do
    if grep -Fxq "$PATHNAME" "$BACKUP/present-files"; then
        SOURCE="$BACKUP/${PATHNAME#/}"
        TEMP="$(mktemp "$(dirname "$PATHNAME")/.rollback.XXXXXX")"

        cp -a "$SOURCE" "$TEMP"
        mv -Tf "$TEMP" "$PATHNAME"
        cmp "$SOURCE" "$PATHNAME"
    else
        rm -f -- "$PATHNAME"
    fi
done

sync

test "$(readlink /boot/initrd.img)" = "$OLD"
sha256sum -c "$BACKUP/boot.sha256"

if grep -Fxq /usr/local/sbin/backup-local \
    "$BACKUP/present-files"; then
    /usr/local/sbin/backup-local --check
fi

rm -f "$WORK/ACTIVATION_COMPLETE"

echo "[PASS] Previous installation restored."
echo "Candidate image retained for diagnostics."
echo "No reboot performed."
ROLLBACK

    chmod 0700 "$work/rollback.sh"
    bash -n "$work/rollback.sh"

    activation_finish() {
        local rc=$?
        trap - EXIT
        set +e

        if [ "$complete" -ne 1 ] || [ "$rc" -ne 0 ]; then
            rc=1

            if [ "$changed" -eq 1 ]; then
                echo "[INFO] Executing automatic rollback."

                if bash "$work/rollback.sh" --locked; then
                    echo "[PASS] Automatic rollback completed."
                else
                    echo "[FAIL] Rollback incomplete. DO NOT REBOOT."
                fi
            fi
        fi

        rm -rf -- "$tmp"

        echo "Activation log: $work/activation.log"
        echo "Rollback: $work/rollback.sh"
        exit "$rc"
    }

    trap activation_finish EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP

    atomic_install() {
        local src="$1" dst="$2" mode="$3" temp

        temp="$(mktemp "$(dirname "$dst")/.install.XXXXXX")"
        install -m "$mode" "$src" "$temp"
        mv -Tf "$temp" "$dst"
        cmp "$src" "$dst"
    }

    printf '%s\n' \
        "KERNEL_VERSION=$kernel" \
        "IMAGE_PATH=$new_image" \
        "IMAGE_SHA256=$digest" \
        > "$tmp/release.conf"

    changed=1

    mkdir -p /opt/odroid-backup /var/lib/odroid-backup
    chmod 0700 /var/lib/odroid-backup

    atomic_install "$image" "$new_image" 0600
    atomic_install host.conf /opt/odroid-backup/host.conf 0600

    atomic_install backup-engine.sh \
        /opt/odroid-backup/backup-engine.sh 0755

    atomic_install backup-local \
        /usr/local/sbin/backup-local 0755

    atomic_install "$tmp/release.conf" \
        /opt/odroid-backup/release.conf 0600

    printf '%s  %s\n' "$digest" "$new_image" |
        sha256sum -c -

    sync

    local link_dir
    link_dir="$(mktemp -d /boot/.odroid-activation.XXXXXX)"

    ln -s "$new_name" "$link_dir/initrd.img"
    mv -Tf "$link_dir/initrd.img" /boot/initrd.img
    rmdir "$link_dir"

    sync

    /usr/local/sbin/backup-local --check
    /usr/local/sbin/backup-local --status

    sha256sum -c "$work/backup/boot.sha256"

    test "$(readlink -f /boot/initrd.img)" = "$new_image"
    test "$(cat /proc/sys/kernel/random/boot_id)" = "$boot_id"
    test ! -e /var/lib/odroid-backup/request
    test ! -L /var/lib/odroid-backup/request

    echo ACTIVATION_COMPLETE > "$work/ACTIVATION_COMPLETE"
    sync

    complete=1

    echo "[PASS] Package installed and boot link activated."
    echo "No reboot or backup performed."
)

if [ "$1" = "--activate-package" ]; then
    activate_install_package "$2" "$3"
    exit 0
fi

if [ "$1" = "--check-package" ]; then
    check_install_package "$2" "$3"
    exit 0
fi

if [ "$1" = "--build-initramfs" ]; then
    build_native_initramfs "$2" "$3" "$4"
    exit 0
fi

echo "===== ODROID-C2 INSTALLATION PREFLIGHT ====="

bash "$SCRIPT_DIR/check-dependencies.sh" \
    "$LIB_DIR/dependencies.conf"

echo
echo "===== STORAGE AND BOOT ENVIRONMENT ====="

ROOT_PARTITION="$(findmnt -n -o SOURCE /)"
ROOT_FSTYPE="$(findmnt -n -o FSTYPE /)"

if [ "$ROOT_FSTYPE" != ext4 ]; then
    echo "[FAIL] EXT4 root filesystem required."
    exit 1
fi

case "$ROOT_PARTITION" in
    /dev/mmcblk[0-9]*p1) ;;
    *)
        echo "[FAIL] Unsupported root partition: $ROOT_PARTITION"
        exit 1
        ;;
esac

test -b "$ROOT_PARTITION"

PARENT="$(lsblk -ndo PKNAME "$ROOT_PARTITION")"
test -n "$PARENT"

DISK="/dev/$PARENT"
test -b "$DISK"

test "$ROOT_PARTITION" = "${DISK}p1"

MMC_TYPE="$(cat "/sys/class/block/$PARENT/device/type")"

if [ "$MMC_TYPE" != SD ]; then
    echo "[FAIL] Only the verified SD storage layout is supported."
    exit 1
fi

PARTITION_COUNT="$(
    lsblk -nr -o TYPE "$DISK" |
        awk '$1 == "part" {n++} END {print n+0}'
)"

test "$PARTITION_COUNT" -eq 1

PTTYPE="$(lsblk -ndo PTTYPE "$DISK")"
test "$PTTYPE" = dos

test "$(blockdev --getss "$DISK")" -eq 512

test ! -e "${DISK}boot0"
test ! -e "${DISK}boot1"

ROOT_UUID="$(blkid -s UUID -o value "$ROOT_PARTITION")"
test -n "$ROOT_UUID"

START_SECTOR="$(cat "/sys/class/block/$(basename "$ROOT_PARTITION")/start")"

test "$START_SECTOR" -gt 0

HEADER_BYTES="$((START_SECTOR * 512))"

echo "[PASS] Single EXT4 root partition on SD storage."
echo "Root device: $DISK"
echo "Root partition: $ROOT_PARTITION"
echo "Root UUID: $ROOT_UUID"
echo "Reserved boot area: $HEADER_BYTES bytes"

KERNEL="$(uname -r)"

test -d "/lib/modules/$KERNEL"

for FILE in \
    /boot/boot.cmd \
    /boot/boot.scr \
    /boot/dietpiEnv.txt \
    /boot/Image \
    /boot/initrd.img
do
    test -s "$FILE"
    echo "[PASS] Boot file: $FILE"
done

test -L /boot/initrd.img
test -f "$(readlink -f /boot/initrd.img)"

test -r /etc/initramfs-tools/initramfs.conf
test -r /etc/initramfs-tools/modules

echo "Active initramfs: $(readlink -f /boot/initrd.img)"
echo "Kernel: $KERNEL"

if [ -e /var/lib/odroid-backup/request ] ||
    [ -L /var/lib/odroid-backup/request ]
then
    echo "[FAIL] Existing backup request requires attention."
    exit 1
fi

echo "[PASS] No pending backup request."

echo
echo "===== AVAILABLE RESOURCES ====="

df -h / /boot
free -h

echo
echo "[PASS] ODROID installation preflight completed."
echo "INSTALLER_PREFLIGHT_COMPLETE"
echo "No installation or reboot performed."
