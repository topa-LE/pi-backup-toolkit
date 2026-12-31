# Raspberry Pi Standalone Backup

The native Raspberry Pi implementation creates offline system
backups directly on the host. A separate build workstation
is not required for normal backup operation.

## Requirements

- Compatible ARM64 Raspberry Pi Linux installation.
- Raspberry Pi firmware supporting one-shot tryboot.
- Compatible initramfs, Partclone and Zstandard utilities.
- Network access to a configured NFS backup destination.
- Administrative privileges for installation and backup activation.

Hardware validation was performed on a Raspberry Pi 3 with
USB SSD storage. Other models and layouts require validation.

## Installation

Clone the repository on the Raspberry Pi:

```bash
git clone https://github.com/topa-LE/pi-backup-toolkit.git
cd pi-backup-toolkit
```

Review the local installation and configuration scripts:

- [install-local.sh](install-local.sh)
- [configure-local.sh](configure-local.sh)
- [Host configuration template](../../lib/raspberry-offline/templates/host.conf.example)

Configure the actual system disk, boot and root partitions,
network interface and NFS destination for your installation.
Do not reuse device names from another host without verification.

## Backup operation

After installation and configuration, check readiness:

```bash
sudo backup-local --check
```

Start an offline backup during an approved maintenance window:

```bash
sudo backup-local --start
```

The backup operation reboots the Raspberry Pi into its dedicated
offline environment. The system returns to normal boot after
the backup process.

## Backup status

```bash
sudo backup-status
sudo backup-status --verify
```

The verification option checks backup integrity.
An incomplete backup must not be used for restoration.

## Progress monitoring

The optional monitor reads the existing NFS backup logs and
archive metadata from a separate Linux workstation.

No additional NAS share or monitoring service is required.

See the [monitoring guide](MONITORING.md).

## Restore status

An external physical restore to a smaller SSD has been
completed and boot-tested successfully.

Adaptive restore components are included as development
utilities. The automatic in-place offline restore workflow
remains experimental and is not approved for unattended
production recovery.

There is no supported standalone restore-local command
in this release.

See the [hardware validation report](../../lib/raspberry-offline/PROVEN.md).

## Configuration and portability

Host-specific settings and credentials remain outside Git.
Use your own NFS destination and storage configuration.

The existing workstation-controlled backup implementation
remains unchanged.
