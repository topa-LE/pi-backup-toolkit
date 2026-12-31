#!/usr/bin/env python3
"""Read-only Raspberry Pi backup telemetry monitor."""

import argparse
import json
import re
import sys
import time
from pathlib import Path

PROGRESS = re.compile(
    r"\bComplete(?:d)?\s*:\s*(\d+(?:\.\d+)?)\s*%",
    re.IGNORECASE,
)

ARCHIVES = (
    "boot.partclone.zst",
    "root.partclone.zst",
)

LOG_LIMIT = 4 * 1024 * 1024


def read_log(directory, name):
    path = directory / name
    try:
        with path.open("rb") as stream:
            size = path.stat().st_size
            stream.seek(max(0, size - LOG_LIMIT))
            return stream.read().decode(
                "utf-8", errors="replace"
            )
    except FileNotFoundError:
        return ""


def progress(text):
    values = [
        float(match.group(1))
        for match in PROGRESS.finditer(text)
    ]
    values = [value for value in values if 0 <= value <= 100]
    return values[-1] if values else None


def archive_sizes(directory):
    sizes = {}

    for line in read_log(
        directory, "archive-sizes.txt"
    ).splitlines():
        fields = line.split()
        if (
            len(fields) == 2
            and fields[0] in ARCHIVES
            and fields[1].isdigit()
        ):
            sizes[fields[0]] = int(fields[1])

    for name in ARCHIVES:
        try:
            sizes[name] = (directory / name).stat().st_size
        except FileNotFoundError:
            pass

    return sizes


def resolve_directory(base, backup_id):
    """Follow the exact backup ID across finalization."""
    if not re.fullmatch(r"\d{8}-\d{6}", backup_id):
        raise ValueError("Invalid backup ID")

    final = base / f"backup-{backup_id}"
    incomplete = base / f"backup-{backup_id}.incomplete"

    for path in (final, incomplete):
        if path.is_symlink():
            raise OSError(f"Unexpected directory symlink: {path}")

    if final.exists() and incomplete.exists():
        raise OSError("Ambiguous backup directories")

    if final.is_dir():
        return final

    if incomplete.is_dir():
        return incomplete

    return final


def detect_logged_phase(backup):
    """Use observed engine messages, never estimated progress."""
    rules = (
        ("Saving disk metadata", "DISK_METADATA"),
        ("Backing up boot partition", "BOOT_COPY_OBSERVED"),
        ("Backing up root partition", "ROOT_COPY_OBSERVED"),
        ("Verifying zstd images", "ZSTD_VERIFICATION"),
        ("Generating SHA-256 checksums", "SHA256_VERIFICATION"),
        ("Finalisiere Backup", "BACKUP_FINALIZATION"),
    )

    phase = None

    for line in backup.splitlines():
        for message, state in rules:
            if message in line:
                phase = state

    return phase


def snapshot(directory, backup_id):
    boot = read_log(directory, "partclone-boot.log")
    root = read_log(directory, "partclone-root.log")
    marker = read_log(directory, "BACKUP_COMPLETE")
    checksums = read_log(directory, "checksum-verify.log")
    backup = read_log(directory, "backup.log")

    boot_percent = progress(boot)
    root_percent = progress(root)

    complete = (
        "STATUS=COMPLETE" in marker.splitlines()
        and f"BACKUP_ID={backup_id}" in marker.splitlines()
    )

    sizes = archive_sizes(directory)
    logged_phase = detect_logged_phase(backup)

    if complete:
        phase = "BACKUP_COMPLETE"
    elif marker:
        phase = "INVALID_COMPLETION_MARKER"
    elif logged_phase in (
        "ZSTD_VERIFICATION",
        "SHA256_VERIFICATION",
        "BACKUP_FINALIZATION",
    ):
        phase = logged_phase
    elif checksums:
        phase = "CHECKSUM_VERIFICATION_OBSERVED"
    elif root_percent == 100:
        phase = "ROOT_COPY_100_FINALIZATION_PENDING"
    elif root or "root.partclone.zst" in sizes:
        phase = "ROOT_COPY_OBSERVED"
    elif boot or "boot.partclone.zst" in sizes:
        phase = "BOOT_COPY_OBSERVED"
    elif logged_phase:
        phase = logged_phase
    else:
        phase = "WAITING_FOR_TELEMETRY"

    return {
        "backup_id": backup_id,
        "directory": str(directory),
        "phase": phase,
        "boot_percent": boot_percent,
        "root_percent": root_percent,
        "archive_sizes": sizes,
        "written_bytes": sum(sizes.values()),
        "size_files_observed": len(sizes),
        "checksum_log_present": bool(checksums),
        "backup_log_present": bool(backup),
        "completion_marker_valid": complete,
        "integrity": "NOT_INDEPENDENTLY_VERIFIED",
        "normal_boot": "NOT_CHECKED",
    }


def bar(value):
    if value is None:
        return "[------------------------] UNKNOWN"

    count = int(value * 24 / 100)
    return (
        "[" + "#" * count + "-" * (24 - count) + "]"
        + f" {value:6.2f}%"
    )


def render(data, elapsed, unchanged):
    print("=" * 64)
    print(" PI BACKUP TOOLKIT - BACKUP MONITOR")
    print("=" * 64)
    print(f" Backup ID : {data['backup_id']}")
    print(f" Phase     : {data['phase']}")
    print(f" Directory : {Path(data['directory']).name}")
    print(f" Boot      : {bar(data['boot_percent'])}")
    print(f" Root      : {bar(data['root_percent'])}")
    print(
        f" NAS data  : "
        f"{data['written_bytes'] / 1024**3:.3f} GiB"
    )
    print(
        f" Size data : "
        f"{data['size_files_observed']}/2 archives"
    )
    print(f" Observed  : {int(elapsed)} seconds")
    print(f" Unchanged : {int(unchanged)} seconds")
    print(f" Integrity : {data['integrity']}")
    print(f" Host boot : {data['normal_boot']}")

    if unchanged >= 120 and not data["completion_marker_valid"]:
        print(" NOTE: No telemetry change for at least 120s.")
        print("       Verification or buffered writes may be active.")

    print("=" * 64, flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--backup-id", required=True)
    parser.add_argument("--watch", action="store_true")
    parser.add_argument(
        "--base",
        action="store_true",
        help="Follow backup directories beneath the supplied base",
    )
    parser.add_argument("--interval", type=float, default=5)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    if not re.fullmatch(r"\d{8}-\d{6}", args.backup_id):
        parser.error("Invalid backup ID")

    if not 1 <= args.interval <= 300:
        parser.error("Interval must be between 1 and 300 seconds")

    started = time.monotonic()
    changed = started
    previous = None

    try:
        while True:
            directory = (
                resolve_directory(args.directory, args.backup_id)
                if args.base else args.directory
            )
            data = snapshot(directory, args.backup_id)

            if args.base:
                current = resolve_directory(
                    args.directory, args.backup_id
                )
                if current != directory:
                    data = snapshot(current, args.backup_id)
            now = time.monotonic()

            if data != previous:
                changed = now
                previous = data

            if args.json:
                print(json.dumps(data, sort_keys=True), flush=True)
            else:
                render(data, now - started, now - changed)

            if data["phase"] == "INVALID_COMPLETION_MARKER":
                return 1

            finalized = (
                not args.base
                or Path(data["directory"]).name
                == f"backup-{args.backup_id}"
            )

            if not args.watch:
                return 0

            if data["completion_marker_valid"] and finalized:
                return 0

            time.sleep(args.interval)

    except KeyboardInterrupt:
        print(
            "Monitoring stopped. Backup process not controlled.",
            file=sys.stderr,
        )
        return 130

    except OSError as error:
        print(f"Telemetry access failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
