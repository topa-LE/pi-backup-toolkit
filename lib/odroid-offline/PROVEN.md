# ODROID-C2 Offline Backup - Proven Reference

## Validation status

The ODROID-C2 offline backup method completed its first
verified production backup on 2026-12-26.

Reference backup: `20261226-152539`

## Supported reference configuration

| Component | Verified configuration |
| --- | --- |
| Hardware | Hardkernel ODROID-C2 |
| Architecture | ARM64 |
| Operating system | DietPi / Debian 13 |
| Kernel | 6.18.63-current-meson64 |
| Storage | SD card |
| Partition table | MBR |
| Filesystem | Single EXT4 root partition |
| Bootloader | Existing U-Boot |
| Backup transport | NFS 4.2 |
| Backup format | Version 2 |
| Imaging | Partclone |
| Compression | Zstandard |

## Backup workflow

1. Validate hardware, kernel, configuration and initramfs.
2. Create an atomic one-shot backup request.
3. Reboot into the dedicated initramfs.
4. Consume the request before mounting the production root.
5. Confirm that the source filesystem is offline.
6. Establish network and NFS connectivity.
7. Save disk metadata and the reserved bootloader area.
8. Save used EXT4 blocks with Partclone and Zstandard.
9. Verify the compressed image and Partclone structure.
10. Generate and verify SHA256 checksums.
11. Publish the completed backup.
12. Unmount the NAS and continue normal DietPi boot.

## Required backup files

- BACKUP_COMPLETE
- SHA256SUMS
- disk-header.bin
- disk.sfdisk
- disk.json
- blkid.txt
- host.conf
- manifest.txt
- root.partclone.zst

The reference SD card reserves 4194304 bytes before its
first partition. Boot files reside inside the EXT4 image.

## Commands

```bash
backup-local --check
backup-local --status
backup-local --start
```

The start command requests a reboot and temporarily
interrupts normal system availability.

## Production verification

- Backup result: SUCCESS
- Exit code: 0
- Required files: 9 of 9
- Payload checksums: 7 of 7
- Zstandard integrity: PASS
- Partclone image integrity: PASS
- SSH reconnection: 457 seconds
- Normal system services: PASS
- Previous backup entries preserved: PASS

The compressed image occupied approximately 1.14 GiB
instead of a 14.84 GiB full-disk image.

## Mandatory GCC runtime

Partclone may load libgcc_s.so.1 dynamically during
thread unwinding. Static dependency inspection alone
does not reliably identify this requirement.

The ODROID initramfs hook explicitly includes the
native ARM64 GCC runtime.

The corrected runtime passed synthetic backup,
image validation and synthetic restore tests.
It subsequently completed the production backup.

The dependency checker must be integrated into the
future installer before native initramfs generation.

## Installation boundaries

Build the initramfs natively for the target kernel
and target host configuration.

Do not deploy the reference host's initramfs directly
to another ODROID without adapting and validating
its configuration.

Keep the original boot image and prepare a rollback
before activating a replacement image.

The dependency checker is read-only and does not
install packages, change boot files or reboot.

## Known limitations

- The automated installer is not complete.
- Production offline restore is not yet verified.
- Retention of ten backups is configured but disabled.
- DietPi login1 warnings occurred during reboot.
- NFS soft mounts require further reliability review.
- A successful image check is not a full restore test.

See release-reference.json for tested package versions,
source fingerprints and exact image measurements.

<!-- BEGIN ODROID-C2-PRODUCTION-VERIFICATION -->
## Production verification — 2026-12-26

The ODROID-C2 offline backup implementation has been verified
on native Hardkernel ODROID-C2 hardware running DietPi.

| Verification | Result |
| --- | --- |
| Native initramfs build | PASS |
| Package validation | PASS |
| Automated installation | PASS |
| Executed installer rollback | PASS |
| Production boot | PASS |
| Offline backup | PASS |
| NAS SHA-256 checksums | 7/7 |
| Required backup files | 9/9 |
| Independent Partclone verification | PASS |
| Automatic SSH recovery | 483 seconds |
| Complete verification cycle | 607 seconds |
| Physical disk capacity | 14.84 GiB |
| Compressed root image | 1.25 GiB |
| Image reduction against raw disk | 91.58% |

Verified kernel: `6.18.63-current-meson64`.

The verified image SHA-256 is
`6864d492635b67d8613f1fe67ca2fbf651b464e7598e17e323f2caa972818651`.

The reserved 4 MiB boot area and partition metadata are
preserved separately. Boot files reside inside the EXT4 image.

The Raspberry Pi implementation remains unchanged.

### Remaining limitations

- Destructive offline restore is not yet production-verified.
- Automatic retention is configured but disabled.
- Automatic rollback after an injected installation failure
  has not yet been tested.
- The missing-package installation branch requires further testing.
- NFS soft mounts retain a data integrity risk during network failure.
- DietPi may report a login1 warning during a successful reboot.
- Only the tested SD storage layout and DHCP configuration are supported.
- Additional ODROID-C2 hardware requires its own native validation.
<!-- END ODROID-C2-PRODUCTION-VERIFICATION -->
