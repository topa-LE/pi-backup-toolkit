<!-- BEGIN ODROID-C2-INSTALLATION-GUIDE -->
# ODROID-C2 Local Offline Backup

The ODROID-C2 implementation uses a native initramfs to back
up an unmounted EXT4 root filesystem to an NFS server.

It preserves the existing U-Boot configuration and returns
to the normal operating system after the backup.

## Supported environment

- Hardkernel ODROID-C2, ARM64
- Single EXT4 root partition on SD storage
- Native initramfs-tools environment
- DHCP networking and NFS 4.2
- Root privileges for installation and backup operations

## Installer commands

Run the installer from a complete repository source tree.

```bash
sudo bash scripts/odroid-local/install-local.sh --check

sudo bash scripts/odroid-local/install-local.sh --plan-packages

sudo bash scripts/odroid-local/install-local.sh --prepare-packages
```

The package preparation command installs missing dependencies.
It does not intentionally upgrade or remove existing packages.

Generate the host configuration and build a native image:

```bash
sudo bash scripts/odroid-local/install-local.sh --generate-config \
    NAS_IP:/export/odroid-c2 10

sudo bash scripts/odroid-local/install-local.sh --build-initramfs \
    NAS_IP:/export/odroid-c2 10 /path/to/output
```

The NAS destination must already be prepared and writable.
Replace example paths with actual installation parameters.

Native build output is not itself an installation package.
Package assembly must include the verified image, configuration,
launcher, engine, dependency manifest and checksums.

## Package validation and activation

Use a trusted package SHA-256 value.

```bash
bash scripts/odroid-local/install-local.sh --check-package \
    /path/to/install-package.tar.gz EXPECTED_SHA256

sudo bash scripts/odroid-local/install-local.sh --activate-package \
    /path/to/install-package.tar.gz EXPECTED_SHA256
```

Activation changes the boot initramfs link but does not reboot.
The installer reports the rollback script and activation log.

Preserve the previous image and the complete rollback chain.

## Daily operation

```bash
sudo backup-local --check
sudo backup-local --status
sudo backup-local --start
```

The start command requests a one-shot offline backup and reboots
the device. The device returns to its normal operating system
after the backup.

Verify the persistent result after reconnecting:

```bash
sudo backup-local --status
```

A successful local result must be accompanied by the NAS
completion marker and valid backup checksums.

A pending request can be cancelled before reboot:

```bash
sudo backup-local --cancel
```

## Verification and limitations

See [PROVEN.md](../../lib/odroid-offline/PROVEN.md) and
[release-reference.json](../../lib/odroid-offline/release-reference.json).

Production restore and automatic retention are not yet enabled
as verified release features. Do not remove rollback images or
previous backups without reviewing their dependencies.
<!-- END ODROID-C2-INSTALLATION-GUIDE -->
