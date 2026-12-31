# Raspberry Offline Backup – Proven Method

## Method

    raspberry-offline-partclone

## Validation status

The backup implementation has been successfully validated on a physical
ARM64 Raspberry Pi laboratory system.

Verified functionality:

- dedicated early-boot/initramfs backup environment
- boot filesystem offline during imaging
- root filesystem offline during imaging
- Partclone filesystem imaging
- zstd compression
- NFS backup destination
- filesystem and partition metadata capture
- SHA-256 validation
- incomplete-to-complete transaction model
- automatic return to the normal operating system

## Current validation level

    BACKUP_STATUS=VERIFIED
    EXTERNAL_RESTORE_STATUS=VERIFIED
    AUTOMATIC_OFFLINE_RESTORE_STATUS=EXPERIMENTAL
    LIVE_MONITORING_STATUS=ACCEPTANCE_PENDING

A successful backup alone does not prove restore capability.

## Physical hardware restoration

On 29 December 2026, a Raspberry Pi 3 system was restored
externally from a backup of a 64 GB SSD to a 32 GB SSD.

The recorded validation included:

- Backup checksum verification.
- Partition geometry adjustment.
- Boot and root partition restoration.
- Full restored root image readback verification.
- Filesystem checks and partition identity verification.
- Successful normal system boot from the restored SSD.

A new standalone offline backup of the restored system
was completed and independently verified on 30 December 2026.

This hardware test validates the external recovery workflow,
not the automatic in-place restore implementation.

## Current limitations

- Automatic in-place offline restore has not passed hardware acceptance.
- Adaptive restore utilities are not an integrated unattended restore workflow.
- Monitoring has been tested against completed backup telemetry.
- Live monitoring acceptance remains pending.
- Validation is specific to the tested hardware and storage layout.

## Local validation evidence

Machine-specific validation evidence is intentionally NOT repository
content.

This includes:

- real IP addresses
- real hostnames
- NAS addresses and paths
- filesystem UUIDs and PARTUUIDs
- boot configuration
- image checksums
- generated initramfs images
- real host configurations

Local validation snapshots are stored outside repository scope below:

    a local reference directory outside the repository

## Repository rule

The reusable implementation must never depend on the laboratory
reference host.

Host-specific values are supplied through local configuration.
