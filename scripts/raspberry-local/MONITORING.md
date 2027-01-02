# Raspberry Pi Backup Monitoring

## Architecture

The optional workstation monitor observes backup telemetry
stored on the NAS. The Raspberry Pi performs its offline
backup independently of the monitoring workstation.

The monitor does not start, stop, modify or restore backups.

## Components

<table width="1012">
<thead>
<tr>
<th width="350" align="left">Component</th>
<th width="662" align="left">Purpose</th>
</tr>
</thead>
<tbody>
<tr>
<td width="350" align="left">backup-monitor.py</td>
<td width="662" align="left">Telemetry parsing and phase detection</td>
</tr>
<tr>
<td width="350" align="left">backup-monitor</td>
<td width="662" align="left">NFS monitoring launcher</td>
</tr>
<tr>
<td width="350" align="left">backup-monitor-from-start</td>
<td width="662" align="left">Activation log adapter</td>
</tr>
<tr>
<td width="350" align="left">backup-monitor-latest</td>
<td width="662" align="left">Latest backup selection</td>
</tr>
</tbody>
</table>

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

<table width="1012">
<thead>
<tr>
<th width="350" align="left">Phase</th>
<th width="662" align="left">Evidence</th>
</tr>
</thead>
<tbody>
<tr>
<td width="350" align="left">Disk metadata</td>
<td width="662" align="left">Backup engine log</td>
</tr>
<tr>
<td width="350" align="left">Boot partition</td>
<td width="662" align="left">Partclone log and archive metadata</td>
</tr>
<tr>
<td width="350" align="left">Root partition</td>
<td width="662" align="left">Partclone log and archive metadata</td>
</tr>
<tr>
<td width="350" align="left">ZSTD verification</td>
<td width="662" align="left">Backup engine log</td>
</tr>
<tr>
<td width="350" align="left">SHA256 verification</td>
<td width="662" align="left">Backup engine log</td>
</tr>
<tr>
<td width="350" align="left">Finalization</td>
<td width="662" align="left">Backup engine log</td>
</tr>
<tr>
<td width="350" align="left">Completion</td>
<td width="662" align="left">Matching completion marker and final directory in watch mode</td>
</tr>
</tbody>
</table>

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

<table width="1012">
<thead>
<tr>
<th width="350" align="left">Milestone</th>
<th width="662" align="left">Result</th>
</tr>
</thead>
<tbody>
<tr>
<td width="350" align="left">RPI-155: telemetry parsing</td>
<td width="662" align="left">20/20</td>
</tr>
<tr>
<td width="350" align="left">RPI-156: phase and directory detection</td>
<td width="662" align="left">22/22</td>
</tr>
<tr>
<td width="350" align="left">RPI-157: NAS and launcher tests</td>
<td width="662" align="left">12/12</td>
</tr>
<tr>
<td width="350" align="left">RPI-158: activation adapter</td>
<td width="662" align="left">11/11</td>
</tr>
</tbody>
</table>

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

<table width="1012">
<thead>
<tr>
<th width="350" align="left">Validation item</th>
<th width="662" align="left">Result</th>
</tr>
</thead>
<tbody>
<tr>
<td width="350" align="left">Hardware</td>
<td width="662" align="left">Raspberry Pi 3 Model B</td>
</tr>
<tr>
<td width="350" align="left">System storage</td>
<td width="662" align="left">32 GB SSD</td>
</tr>
<tr>
<td width="350" align="left">Backup method</td>
<td width="662" align="left">Offline backup using one-shot tryboot</td>
</tr>
<tr>
<td width="350" align="left">Monitoring duration</td>
<td width="662" align="left">38 minutes 32 seconds</td>
</tr>
<tr>
<td width="350" align="left">Compressed archive size</td>
<td width="662" align="left">3.998 GiB</td>
</tr>
<tr>
<td width="350" align="left">Boot partition progress</td>
<td width="662" align="left">100%</td>
</tr>
<tr>
<td width="350" align="left">Root partition progress</td>
<td width="662" align="left">100%</td>
</tr>
<tr>
<td width="350" align="left">Backup completion detection</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">SHA-256 verification</td>
<td width="662" align="left">8/8 PASS</td>
</tr>
<tr>
<td width="350" align="left">Independent Partclone checks</td>
<td width="662" align="left">2/2 PASS</td>
</tr>
<tr>
<td width="350" align="left">Return to normal operating system</td>
<td width="662" align="left">PASS</td>
</tr>
<tr>
<td width="350" align="left">Previous backup directories retained</td>
<td width="662" align="left">4/4 PASS</td>
</tr>
</tbody>
</table>

Archive integrity and host reboot were verified separately
after monitoring completed. The monitor itself remains
read-only and does not independently certify archive integrity
or host boot success.

Automatic monitor invocation is not installed. Automatic
offline restore remains experimental and was not executed
during this acceptance test.
