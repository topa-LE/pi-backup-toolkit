# Raspberry Pi Backup Monitoring

## Architecture

The optional workstation monitor observes backup telemetry
stored on the NAS. The Raspberry Pi performs its offline
backup independently of the monitoring workstation.

The monitor does not start, stop, modify or restore backups.

## Components

| Component | Purpose |
| --- | --- |
| backup-monitor.py | Telemetry parsing and phase detection |
| backup-monitor | NFS monitoring launcher |
| backup-monitor-from-start | Activation log adapter |
| backup-monitor-latest | Latest backup selection |

## Requirements

- Python 3 and Bash on the monitoring workstation.
- An existing NFS mount containing the backup host directory.
- Read access to backup logs and archive metadata.
- The exact backup ID or its captured activation log.

## Monitor an existing backup

Run from the repository root.

```bash
scripts/raspberry-local/backup-monitor \
    /mnt/pi-backups \
    nas.example.org:/exports/pi-backups \
    raspberry-pi \
    20260101-120000
```

The addresses and paths above are deployment examples.
Supply the values appropriate to the target installation.

Append `--once` to display a single snapshot.

## Attach using an activation log

Capture the output of the native backup launcher when
performing an authorized backup.

The activation log must contain the backup ID followed by
the native offline backup activation message.

```bash
scripts/raspberry-local/backup-monitor-from-start \
    /mnt/pi-backups \
    nas.example.org:/exports/pi-backups \
    raspberry-pi \
    /path/to/activation.log
```

The adapter extracts the backup ID and attaches monitoring.
It does not execute the native backup launcher.

## Observed backup phases

| Phase | Evidence |
| --- | --- |
| Disk metadata | Backup engine log |
| Boot partition | Partclone log and archive metadata |
| Root partition | Partclone log and archive metadata |
| ZSTD verification | Backup engine log |
| SHA256 verification | Backup engine log |
| Finalization | Backup engine log |
| Completion | Matching completion marker and final directory in watch mode |

## Operational behavior

- Progress percentages originate from Partclone logs.
- Compressed archive sizes are observed, not estimated.
- The monitor follows the exact backup ID across directory renaming.
- Default polling interval is five seconds.
- Default watch timeout is 90 minutes.
- Ctrl+C stops monitoring, not the Raspberry Pi backup.
- Unchanged telemetry alone does not establish a stalled backup.
- NFS caching and buffered writes may delay visible progress.
- Hard NFS mounts may delay process termination during outages.

## Verification boundaries

A completion marker is not an independent integrity check.
Normal host boot and restore success are not verified by
this monitor.

Use the native backup status and verification procedures
for independent backup acceptance.

## Development validation

| Milestone | Result |
| --- | --- |
| RPI-155: telemetry parsing | 20/20 |
| RPI-156: phase and directory detection | 22/22 |
| RPI-157: NAS and launcher tests | 12/12 |
| RPI-158: activation adapter | 11/11 |

Total recorded component checks: 65/65.

Real completed backup telemetry was used for NAS validation.
Directory transitions and activation handoff were simulated.

An end-to-end live backup monitoring test passed on 31 December 2026.
Automatic invocation during backup activation is not installed.
The native backup launcher remains unchanged.

## Quick start: Monitor the latest backup

Use the existing NFS backup mount on a separate Linux
monitoring workstation. No additional NAS share or
monitoring service is required.

Set the mount point, NFS source and Raspberry Pi hostname
to match your own environment.

```bash
cd scripts/raspberry-local

MOUNT="/mnt/pi-backups"
SOURCE="nas.example.org:/exports/pi-backups"
HOST="raspberry-pi"

./backup-monitor-latest "$MOUNT" "$SOURCE" "$HOST"
```

For a single status snapshot:

```bash
./backup-monitor-latest "$MOUNT" "$SOURCE" "$HOST" --once
```

The launcher selects the newest backup ID and follows
that backup until completion or the monitoring timeout.

The monitor displays:

- Boot and root partition progress.
- Current archive sizes.
- Backup phase and incomplete directory status.
- Observed monitoring time.
- Backup completion marker status.

The monitor does not start, stop or modify a backup.
Pressing Ctrl+C stops monitoring only.

A completion marker does not replace independent archive
integrity verification or a successful normal boot check.

For a newly initiated backup, use the exact backup ID
or the backup-monitor-from-start launcher to avoid
selecting an older completed backup before the new
directory appears.

The latest-backup launcher has been validated against
an existing completed backup. Live acceptance was completed during a regular offline backup
on 31 December 2026.

## Verified live backup acceptance

The independent monitor passed an end-to-end hardware
acceptance test on 31 December 2026.

| Validation item | Result |
| --- | --- |
| Hardware | Raspberry Pi 3 Model B |
| System storage | 32 GB SSD |
| Backup method | Offline backup using one-shot tryboot |
| Monitoring duration | 38 minutes 32 seconds |
| Compressed archive size | 3.998 GiB |
| Boot partition progress | 100% |
| Root partition progress | 100% |
| Backup completion detection | PASS |
| SHA-256 verification | 8/8 PASS |
| Independent Partclone checks | 2/2 PASS |
| Return to normal operating system | PASS |
| Previous backup directories retained | 4/4 PASS |

Archive integrity and host reboot were verified separately
after monitoring completed. The monitor itself remains
read-only and does not independently certify archive integrity
or host boot success.

Automatic monitor invocation is not installed. Automatic
offline restore remains experimental and was not executed
during this acceptance test.
