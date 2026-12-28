<!-- ODROID_C2_DOCUMENTATION_V1 -->

# ODROID-C2 Offline Backup and Restore

<img src="assets/odroid-c2-workflow.svg" width="1012" alt="ODROID-C2 offline backup and restore architecture">

## Overview

The ODROID-C2 integration provides an offline backup and recovery
workflow for supported DietPi ARM64 systems. It uses a native
initramfs environment to access the root filesystem before the
normal operating system starts.

The physical restore workflow was successfully tested on real
ODROID-C2 hardware on 28 December 2026, without removing the
installed microSD card.

## Supported storage layout

<table width="1012">
<tr>
<th width="350" align="left">Component</th>
<th width="662" align="left">Tested configuration</th>
</tr>
<tr>
<td width="350" align="left">Hardware</td>
<td width="662" align="left">Hardkernel ODROID-C2</td>
</tr>
<tr>
<td width="350" align="left">Architecture</td>
<td width="662" align="left">ARM64 / AArch64</td>
</tr>
<tr>
<td width="350" align="left">Operating system</td>
<td width="662" align="left">DietPi</td>
</tr>
<tr>
<td width="350" align="left">Storage</td>
<td width="662" align="left">microSD card</td>
</tr>
<tr>
<td width="350" align="left">Partition table</td>
<td width="662" align="left">DOS / MBR</td>
</tr>
<tr>
<td width="350" align="left">Logical sector size</td>
<td width="662" align="left">512 bytes</td>
</tr>
<tr>
<td width="350" align="left">Root filesystem</td>
<td width="662" align="left">Single EXT4 partition</td>
</tr>
<tr>
<td width="350" align="left">Reserved boot area</td>
<td width="662" align="left">4 MiB in the tested configuration</td>
</tr>
<tr>
<td width="350" align="left">Backup storage</td>
<td width="662" align="left">NFS 4.2</td>
</tr>
<tr>
<td width="350" align="left">Compression</td>
<td width="662" align="left">Zstandard</td>
</tr>
<tr>
<td width="350" align="left">Filesystem imaging</td>
<td width="662" align="left">Partclone</td>
</tr>
</table>

Unlike the tested Raspberry Pi layout, the ODROID-C2 does not
require a separate FAT32 boot partition for this workflow.

Other partition layouts, eMMC devices and different hardware
must not be treated as automatically supported.

## Backup architecture

The backup launcher schedules a one-shot operation. During the
next boot, the initramfs creates a backup while the normal root
filesystem is offline.

The backup preserves both the reserved disk boot area and the
used blocks of the EXT4 root filesystem. Partclone and Zstandard
avoid storing a full uncompressed copy of unused SD capacity.

### Backup format

<table width="1012">
<tr>
<th width="350" align="left">File</th>
<th width="662" align="left">Purpose</th>
</tr>
<tr>
<td width="350" align="left"><code>disk.sfdisk</code></td>
<td width="662" align="left">Partition table description</td>
</tr>
<tr>
<td width="350" align="left"><code>disk.json</code></td>
<td width="662" align="left">Disk geometry metadata</td>
</tr>
<tr>
<td width="350" align="left"><code>disk-header.bin</code></td>
<td width="662" align="left">Reserved disk boot area</td>
</tr>
<tr>
<td width="350" align="left"><code>blkid.txt</code></td>
<td width="662" align="left">Filesystem identification</td>
</tr>
<tr>
<td width="350" align="left"><code>host.conf</code></td>
<td width="662" align="left">Host-specific backup configuration</td>
</tr>
<tr>
<td width="350" align="left"><code>manifest.txt</code></td>
<td width="662" align="left">Backup metadata</td>
</tr>
<tr>
<td width="350" align="left"><code>root.partclone.zst</code></td>
<td width="662" align="left">Compressed root filesystem image</td>
</tr>
<tr>
<td width="350" align="left"><code>SHA256SUMS</code></td>
<td width="662" align="left">Integrity checksums</td>
</tr>
<tr>
<td width="350" align="left"><code>BACKUP_COMPLETE</code></td>
<td width="662" align="left">Backup completion marker</td>
</tr>
</table>

A backup must have valid completion metadata and matching
checksums before it is considered eligible for restoration.

Host-specific backup files and configuration must remain private.

## Restore architecture

The restore process distinguishes verification from destructive
restoration.

The initial restore plan reads the selected NAS backup without
writing to the target SD card.

The physical operation requires explicit authorization, a
verified backup ID, an approved manifest checksum and a
host-specific destructive confirmation.

When armed, the request is processed during the next boot,
before the root filesystem is mounted for normal operation.

The initramfs performs the requested operation offline, verifies
the restored data and records the physical restore result.

## Operator commands

Run these commands as an authorized administrator on a system
with the verified ODROID-C2 backup and restore release installed.

### Inspect backup and restore status

```bash
backup-local --check
restore-local --status
restore-local --help
```

### Verify a selected backup

Replace the example backup ID with the intended backup.

```bash
restore-local --plan 20260101-120000
```

Review the reported hostname, target disk, target partition,
filesystem identity and backup manifest checksum.

Expected successful plan indicators:

```text
BACKUP_CHECKSUMS=7/7
GEOMETRY_CHECK=PASS
NAS_ACCESS=READ_ONLY
RESTORE_REQUEST_CREATED=NO
PLAN_STATUS=VERIFIED
```

### Physical restore authorization

**Warning:** A physical restore overwrites the selected system.
Changes made after the backup can be lost. Incorrect storage
selection or interrupted writes can leave a system unbootable.

A separately verified recovery method is strongly recommended.

The launcher supports the following interface:

```text
restore-local --start BACKUP_ID MANIFEST_SHA256 CONFIRMATION
restore-local --cancel BACKUP_ID
```

The required confirmation format is:

```text
ERASE-HOSTNAME-BACKUP_ID
```

The start command is blocked unless the separately approved
physical restore release is enabled. It schedules an operation
but does not reboot the system automatically.

Do not bypass release verification, construct requests manually
or enable physical restoration on an unidentified target.

The cancellation command applies to a pending physical restore
request that has not yet been consumed.

## Safety mechanisms

- Native ARM64 initramfs and runtime dependencies.
- Separation of backup and restore requests.
- Shared operation locking.
- Strict request validation and one-shot consumption.
- Read-only NAS access during restore planning and recovery.
- Backup completion and SHA-256 integrity verification.
- Host, filesystem and storage geometry validation.
- Explicit authorization of destructive restoration.
- Persistent physical restore result.
- Physical restore disabled after the verified deployment.

## Real hardware validation

<table width="1012">
<tr>
<th width="350" align="left">Test</th>
<th width="662" align="left">Result</th>
</tr>
<tr>
<td width="350" align="left">Native ARM64 initramfs build</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">NAS backup integrity</td>
<td width="662" align="left">7/7</td>
</tr>
<tr>
<td width="350" align="left">Restore target geometry</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">Physical SD restoration</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">Persistent restore result</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">Restored EXT4 root filesystem</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">One-shot request consumption</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">Normal system availability</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">Application services</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">Final backup and restore deployment</td>
<td width="662" align="left">PASS</td>
</tr>
</table>

The tested compressed root image occupied 1,341,795,270 bytes
and the reserved boot area occupied 4,194,304 bytes.

The monitored physical recovery operation completed in
460 seconds, approximately 7 minutes and 40 seconds.

This is a recorded result for one hardware and backup
configuration, not a guaranteed recovery duration.

## Post-restore maintenance

A restored system contains the software and configuration
that existed when the backup was captured.

Consequently, a backup made before restore support was deployed
may not contain the new restore launcher or runtime. Reinstall
the verified release when required.

The restored historical backup status may show `STATUS=RUNNING`
even when no request exists. Verify the NAS completion marker
and checksums independently rather than treating this historical
record as evidence of an active backup.

After kernel or DietPi upgrades, verify compatibility of the
selected initramfs and boot configuration before authorizing
a new offline operation.

## Development and deployment

The development repository is maintained independently of
the production host.

The native initramfs is built on compatible ODROID-C2 ARM64
hardware and verified before activation.

Source locations:

- `scripts/odroid-local/backup-local`
- `scripts/odroid-local/restore-local`
- `scripts/odroid-local/install-local.sh`
- `lib/odroid-offline/backup-engine.sh`
- `lib/odroid-offline/restore-engine.sh`
- `lib/odroid-offline/restore-request.sh`
- `lib/odroid-offline/initramfs-tools/`

The recorded final deployment used a verified release package.
This document does not claim that a fresh general-purpose
installer has undergone the same complete deployment test.

The ODROID-C2 validation does not establish physical restore
compatibility with Raspberry Pi hardware.

---

[Return to the project README](../../README.md)
