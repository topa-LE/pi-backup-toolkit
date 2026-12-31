<!-- PI_BACKUP_TOOLKIT_HERO_BEGIN -->
<p align="center">
  <img src="docs/assets/pi-backup-toolkit-hero.webp" width="837" alt="Pi Backup Toolkit - Offline Backup and Restore - AI-generated illustration">
</p>
<!-- PI_BACKUP_TOOLKIT_HERO_END -->

<div align="center">

# 🥧 Pi Backup Toolkit

### Offline System Backup and Restore for Raspberry Pi and ODROID-C2

A portable, repository-based backup toolkit for Raspberry Pi and ARM Linux systems.
Designed for offline partition imaging, verified backups and controlled restoration.

<p>
  <img src="https://img.shields.io/badge/Platform-Raspberry%20Pi-C51A4A?logo=raspberrypi&logoColor=white" alt="Raspberry Pi">
  <img src="https://img.shields.io/badge/Architecture-ARM64-blue" alt="ARM64">
  <img src="https://img.shields.io/badge/Shell-Bash-4EAA25?logo=gnubash&logoColor=white" alt="Bash">
  <img src="https://img.shields.io/badge/Imaging-Partclone-orange" alt="Partclone">
  <img src="https://img.shields.io/badge/Compression-Zstandard-7765E3" alt="Zstandard">
  <img src="https://img.shields.io/badge/Integrity-SHA--256-success" alt="SHA-256">
</p>

<table width="837">
<tr>
<td width="279" align="center"><a href="#overview"><img src="docs/assets/navigation/pi-toolkit-overview.svg" width="279" alt="Overview"/></a></td>
<td width="279" align="center"><a href="#features"><img src="docs/assets/navigation/pi-toolkit-features.svg" width="279" alt="Features"/></a></td>
<td width="279" align="center"><a href="#architecture"><img src="docs/assets/navigation/pi-toolkit-architecture.svg" width="279" alt="Architecture"/></a></td>
</tr>
<tr>
<td width="279" align="center"><a href="#installation"><img src="docs/assets/navigation/pi-toolkit-installation.svg" width="279" alt="Installation"/></a></td>
<td width="279" align="center"><a href="#configuration"><img src="docs/assets/navigation/pi-toolkit-configuration.svg" width="279" alt="Configuration"/></a></td>
<td width="279" align="center"><a href="#usage"><img src="docs/assets/navigation/pi-toolkit-usage.svg" width="279" alt="Usage"/></a></td>
</tr>
<tr>
<td width="279" align="center"><a href="#restoration"><img src="docs/assets/navigation/pi-toolkit-restoration.svg" width="279" alt="Restoration"/></a></td>
<td width="279" align="center"><a href="#odroid-c2"><img src="docs/assets/navigation/pi-toolkit-odroid-c2.svg" width="279" alt="ODROID-C2"/></a></td>
<td width="279" align="center"><a href="#backup-safety"><img src="docs/assets/navigation/pi-toolkit-backup-safety.svg" width="279" alt="Backup Safety"/></a></td>
</tr>
<tr>
<td width="279" align="center"><a href="#repository-structure"><img src="docs/assets/navigation/pi-toolkit-repository-structure.svg" width="279" alt="Repository"/></a></td>
<td width="279" align="center"><a href="#validation-status"><img src="docs/assets/navigation/pi-toolkit-validation-status.svg" width="279" alt="Validation"/></a></td>
<td width="279" align="center"><a href="#development"><img src="docs/assets/navigation/pi-toolkit-development.svg" width="279" alt="Development"/></a></td>
</tr>
</table>

</div>

---

<a name="overview"></a>

<p align="center">
  <img src="docs/assets/section-headers/overview.svg" alt="Overview" width="837">
</p>

Pi Backup Toolkit provides offline system backup and recovery for supported Raspberry Pi and ODROID-C2 systems. Physical restoration has passed hardware tests on both ODROID-C2 and Raspberry Pi. The Raspberry Pi test used external restoration to a smaller SSD followed by a successful system boot.

Unlike conventional file-based backups, the toolkit operates outside the running operating system.

The Raspberry Pi boots into a dedicated initramfs environment, allowing its boot and root partitions to be backed up without actively mounted filesystems.

Backup images are compressed, checksummed and stored on a network backup destination.

The project is developed as a portable Git repository. Each installation maintains its own host configurations and SSH credentials outside the shared project code.

<a name="features"></a>

<p align="center">
  <img src="docs/assets/section-headers/features.svg" alt="Features" width="837">
</p>

<table width="837" style="width:837px;table-layout:fixed;text-align:left;">
<colgroup>
<col width="261" style="width:261px;">
<col width="576" style="width:576px;">
</colgroup>
<tr>
<td width="261" valign="top">

**🛡️ Offline Backup**

- Dedicated initramfs environment
- Offline boot partition
- Offline root partition
- Partclone imaging

</td>
<td width="576" valign="top">

**🔐 Backup Integrity**

- Zstandard compression
- SHA-256 checksums
- Image verification
- Backup completion markers
- Incomplete backup protection

</td>
</tr>
<tr>
<td width="261" valign="top">

**🌐 Network Storage**

- NFS backup destination
- Network configuration
- Centralized backup storage

</td>
<td width="576" valign="top">

**⚙️ Backup Management**

- Multiple host configurations
- SSH-based remote management
- Backup status inspection
- Optional backup progress monitoring
- Retention management
- Controlled restore operations

</td>
</tr>
</table>

<a name="architecture"></a>

<p align="center">
  <img src="docs/assets/section-headers/architecture.svg" alt="Architecture" width="837">
</p>

The toolkit separates shared management utilities from platform-specific offline backup and restore implementations:

<table width="837" style="width:837px;table-layout:fixed;text-align:left;">
<colgroup>
<col width="261" style="width:261px;">
<col width="576" style="width:576px;">
</colgroup>
<tr>
<th width="261" align="left">Component</th>
<th width="576" align="left">Responsibility</th>
</tr>
<tr>
<td width="261" align="left">bin/</td>
<td width="576" align="left">Backup launcher, core management, retention and restoration</td>
</tr>
<tr>
<td width="261" align="left">lib/raspberry-offline/</td>
<td width="576" align="left">Raspberry Pi backup engine, monitoring and restore components</td>
</tr>
<tr>
<td width="261" align="left">lib/odroid-offline/</td>
<td width="576" align="left">ODROID-C2 offline backup, restore engine and request validation</td>
</tr>
<tr>
<td width="261" align="left">scripts/odroid-local/</td>
<td width="576" align="left">ODROID-C2 host-local installation and operator utilities</td>
</tr>
<tr>
<td width="261" align="left">config/</td>
<td width="576" align="left">Public examples and local host configurations</td>
</tr>
</table>

<p align="center">
  <img src="docs/assets/backup-workflow-header.svg" alt="Backup workflow" width="837">
</p>

<p align="center">
  <img src="docs/assets/backup-workflow.svg"
       alt="Raspberry Pi offline backup workflow"
       width="837">
</p>

<a name="requirements"></a>

<p align="center">
  <img src="docs/assets/section-headers/requirements.svg" alt="Requirements" width="837">
</p>

### Workstation

- Linux workstation
- Bash
- SSH and SCP
- SHA-256 utilities
- Standard GNU/Linux command-line tools

### Raspberry Pi

- Supported ARM64 Linux installation
- SSH access
- Boot configuration supporting the toolkit's tryboot workflow
- Partclone and Zstandard support in the backup environment
- Network access to an NFS backup destination

<a name="installation"></a>

<p align="center">
  <img src="docs/assets/section-headers/installation.svg" alt="Installation" width="837">
</p>

Clone the repository:

```bash
git clone git@github.com:topa-LE/pi-backup-toolkit.git
cd pi-backup-toolkit
```

Run the installer:

```bash
./scripts/install.sh
```

The installer checks the required commands and project structure, creates the local workstation configuration and verifies executable permissions.

No personal SSH credentials or host configurations are included in the repository.

<a name="configuration"></a>

<p align="center">
  <img src="docs/assets/section-headers/configuration.svg" alt="Configuration" width="837">
</p>

### 1. Workstation configuration

The installer creates:

```text
config/local/toolkit.conf
```

Configure your own SSH private key:

```bash
WORKSTATION_SSH_KEY=/path/to/your/ssh/private/key
```

This file is local and excluded from Git.

### 2. Backup host configuration

Create a host configuration based on:

```text
config/hosts/example.conf
```

Each host has its own configuration containing:

- Hostname and IP address
- SSH user
- System disk and partition devices
- NAS server and backup destination
- Remote backup engine location
- Retention settings

Real host configurations are excluded from Git.

### 3. Raspberry Pi backup configuration

The Raspberry Pi uses a separate configuration:

```text
/etc/workstation-backup/host.conf
```

The public template is located at:

```text
lib/raspberry-offline/templates/host.conf.example
```

It defines the storage devices, network interface, backup mount, NFS destination and backup parameters.

<a name="usage"></a>

<p align="center">
  <img src="docs/assets/section-headers/usage.svg" alt="Usage" width="837">
</p>

The main entry point is `backup-host`.

### List configured hosts

```bash
./bin/backup-host --list
```

### Inspect backup status

```bash
./bin/backup-host --status example-linux-host
```

### Preview a live backup

```bash
./bin/backup-host --preview-live example-linux-host
```

### Start a backup

```bash
./bin/backup-host example-linux-host
```

### Retention dry-run

```bash
./bin/backup-retention --dry-run example-linux-host
```

### Apply retention

```bash
./bin/backup-retention example-linux-host
```

<a name="restoration"></a>

<p align="center">
  <img src="docs/assets/section-headers/restoration.svg" alt="Restoration" width="837">
</p>

The toolkit includes a dedicated restore utility:

```bash
./bin/restore-host example-linux-host
```

The restoration process includes:

- Backup completion verification
- SHA-256 checksum verification
- Target block-device validation
- Mounted-device protection
- Disk capacity validation
- Explicit destructive-operation confirmation
- Partition restoration using Partclone
- Filesystem checks
- UUID and PARTUUID verification

**WARNING:** Restoration overwrites the selected target disk. Always verify the target device and backup before confirming a restore operation.

A successful backup does not automatically prove successful restoration. Full restore validation requires an actual restore and subsequent boot test.

### Raspberry Pi standalone operation

The host-local backup implementation runs directly on the
Raspberry Pi without requiring a separate build workstation.

- [Standalone installation and operator guide](scripts/raspberry-local/README.md)
- [Backup monitoring and progress display](scripts/raspberry-local/MONITORING.md)
- [Hardware validation and restore limitations](lib/raspberry-offline/PROVEN.md)

The tested external restore workflow successfully recovered
a Raspberry Pi 3 system onto a smaller SSD.

The automatic in-place offline restore implementation remains
experimental and has not passed end-to-end hardware acceptance.
Do not use it as an unattended production recovery procedure.

<a name="backup-safety"></a>

<p align="center">
  <img src="docs/assets/section-headers/backup-safety.svg" alt="Backup Safety" width="837">
</p>

The toolkit uses several mechanisms to protect backup integrity:

<table width="837" style="width:837px;table-layout:fixed;text-align:left;">
<colgroup>
<col width="261" style="width:261px;">
<col width="576" style="width:576px;">
</colgroup>
<tr>
<th width="261" align="left">Protection</th>
<th width="576" align="left">Purpose</th>
</tr>
<tr>
<td width="261" align="left">BACKUP_COMPLETE</td>
<td width="576" align="left">Marks a successfully completed backup</td>
</tr>
<tr>
<td width="261" align="left">SHA256SUMS</td>
<td width="576" align="left">Stores image checksums</td>
</tr>
<tr>
<td width="261" align="left">.incomplete</td>
<td width="576" align="left">Identifies unfinished backup operations</td>
</tr>
<tr>
<td width="261" align="left">Zstandard verification</td>
<td width="576" align="left">Checks compressed backup images</td>
</tr>
<tr>
<td width="261" align="left">UUID / PARTUUID</td>
<td width="576" align="left">Validates restored partition identity</td>
</tr>
<tr>
<td width="261" align="left">Confirmation token</td>
<td width="576" align="left">Protects destructive restore operations</td>
</tr>
</table>

Incomplete backups are not treated as valid completed backups.

<a name="repository-structure"></a>

<p align="center">
  <img src="docs/assets/section-headers/repository-structure.svg" alt="Repository Structure" width="837">
</p>

```text
pi-backup-toolkit/
├── bin/
│   ├── backup-host
│   ├── backup-host-core
│   ├── backup-retention
│   └── restore-host
│
├── config/
│   ├── hosts/
│   │   ├── example.conf
│   │   └── README.md
│   └── local/
│       └── toolkit.conf.example
│
├── lib/
│   ├── raspberry-offline/
│   │   ├── backup-engine.sh
│   │   ├── backup-monitor.py
│   │   ├── restore-engine.sh
│   │   ├── PROVEN.md
│   │   ├── initramfs-tools/
│   │   ├── reference/
│   │   └── templates/
│   └── odroid-offline/
│
├── scripts/
│   ├── install.sh
│   ├── raspberry-local/
│   └── odroid-local/
│
├── systemd/
│   └── workstation-backup-diagnostics.service.example
│
├── .gitignore
└── README.md
```

<!-- ODROID_C2_README_V1_BEGIN -->

<a name="odroid-c2"></a>

## ODROID-C2 Offline Backup and Restore

<p align="center">
  <a href="docs/odroid-c2/offline-backup-restore.md">
    <img src="docs/odroid-c2/assets/odroid-c2-hero.svg" width="837" alt="ODROID-C2 offline backup and restore">
  </a>
</p>

The native ODROID-C2 implementation supports the tested
single-partition EXT4 microSD layout with a reserved disk boot area.

<table width="837">
<tr>
<th width="261" align="left">Feature</th>
<th width="576" align="left">Status</th>
</tr>
<tr>
<td width="261" align="left">Offline backup</td>
<td width="576" align="left">Verified</td>
</tr>
<tr>
<td width="261" align="left">Native ARM64 initramfs</td>
<td width="576" align="left">Verified</td>
</tr>
<tr>
<td width="261" align="left">NAS backup integrity</td>
<td width="576" align="left">7/7 checksums verified</td>
</tr>
<tr>
<td width="261" align="left">Physical microSD restoration</td>
<td width="576" align="left">Hardware tested successfully</td>
</tr>
<tr>
<td width="261" align="left">Recovery duration</td>
<td width="576" align="left">460 seconds in the recorded hardware test</td>
</tr>
<tr>
<td width="261" align="left">Destructive restore authorization</td>
<td width="576" align="left">Disabled by default</td>
</tr>
</table>

Physical restoration was successfully validated on 28 December 2026
without removing the installed microSD card.

Explore the [ODROID-C2 architecture, safety mechanisms and operator guide](docs/odroid-c2/offline-backup-restore.md).

The recorded validation is specific to the tested ODROID-C2 layout.
It does not constitute a physical restore test on Raspberry Pi.

<!-- ODROID_C2_README_V1_END -->

<a name="validation-status"></a>

<p align="center">
  <img src="docs/assets/section-headers/validation-status.svg" alt="Validation Status" width="837">
</p>

<table width="837" style="width:837px;table-layout:fixed;text-align:left;">
<colgroup>
<col width="261" style="width:261px;">
<col width="576" style="width:576px;">
</colgroup>
<tr>
<th width="261" align="left">Component</th>
<th width="576" align="left">Status</th>
</tr>
<tr>
<td width="261" align="left">Offline backup implementation</td>
<td width="576" align="left">Verified on laboratory ARM64 system</td>
</tr>
<tr>
<td width="261" align="left">Partclone imaging</td>
<td width="576" align="left">Verified</td>
</tr>
<tr>
<td width="261" align="left">Zstandard compression</td>
<td width="576" align="left">Verified</td>
</tr>
<tr>
<td width="261" align="left">SHA-256 verification</td>
<td width="576" align="left">Verified</td>
</tr>
<tr>
<td width="261" align="left">NFS backup storage</td>
<td width="576" align="left">Verified</td>
</tr>
<tr>
<td width="261" align="left">Completion handling</td>
<td width="576" align="left">Verified</td>
</tr>
<tr>
<td width="261" align="left">Raspberry Pi external restore</td>
<td width="576" align="left">Hardware tested successfully</td>
</tr>
<tr>
<td width="261" align="left">Raspberry Pi restore and boot test</td>
<td width="576" align="left">Passed using external restoration</td>
</tr>
<tr>
<td width="261" align="left">Automatic in-place restore</td>
<td width="576" align="left">Experimental; acceptance pending</td>
</tr>
<tr>
<td width="261" align="left">Backup monitoring</td>
<td width="576" align="left">Completed backup validated; live acceptance pending</td>
</tr>
</table>

Raspberry Pi validation is documented in the [hardware validation report](lib/raspberry-offline/PROVEN.md). The separate ODROID-C2 hardware validation is described in the [ODROID-C2 documentation](docs/odroid-c2/offline-backup-restore.md).

<a name="development"></a>

<p align="center">
  <img src="docs/assets/section-headers/development.svg" alt="Development" width="837">
</p>

The project is maintained as a portable Git repository.

Development, testing and improvements are performed against the repository version.

Machine-specific settings, credentials and validation evidence remain outside the shared source code.

Contributions and improvements should preserve the backup integrity and restoration safety mechanisms.

<p align="left">Made with ❤️ by <a href="https://github.com/topa-LE">topa-LE</a> · <a href="LICENSE">MIT License</a></p>
