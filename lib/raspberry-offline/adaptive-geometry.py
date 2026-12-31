#!/usr/bin/env python3
"""Plan external Raspberry Pi MBR adaptive restores."""

import argparse
import json
import re
import struct
import sys
from pathlib import Path

SECTOR = 512
MIB = 1024 ** 2
GIB = 1024 ** 3


def require(condition, message):
    if not condition:
        raise ValueError(message)


def positive_int(value, name):
    require(type(value) is int and value > 0,
            f"Invalid {name}")
    return value


def plan_geometry(metadata, header, target_bytes,
                  root_bytes, reserve_bytes=MIB):
    positive_int(target_bytes, "target capacity")
    positive_int(root_bytes, "root capacity")
    positive_int(reserve_bytes, "reserve capacity")

    require(target_bytes % SECTOR == 0,
            "Target capacity is not sector aligned")
    require(root_bytes % 4096 == 0,
            "Root capacity is not block aligned")
    require(reserve_bytes % SECTOR == 0,
            "Reserve capacity is not sector aligned")

    table = metadata["partitiontable"]

    require(table["label"] == "dos",
            "Only MBR partition tables are supported")
    require(table["unit"] == "sectors",
            "Unsupported geometry unit")
    require(table["sectorsize"] == SECTOR,
            "Unsupported logical sector size")

    disk_id = table["id"]

    require(isinstance(disk_id, str)
            and re.fullmatch(r"0x[0-9a-fA-F]{8}", disk_id),
            "Invalid MBR disk identifier")

    parts = table["partitions"]

    require(len(parts) == 2,
            "Exactly two primary partitions required")

    boot, root = parts

    require(boot["type"].lower() in ("b", "c"),
            "Unsupported boot partition type")
    require(root["type"].lower() == "83",
            "Unsupported root partition type")

    boot_start = positive_int(boot["start"], "boot start")
    boot_size = positive_int(boot["size"], "boot size")
    root_start = positive_int(root["start"], "root start")
    root_size = positive_int(root["size"], "root size")

    require(boot_start + boot_size <= root_start,
            "Original partitions overlap")

    require(len(header) == boot_start * SECTOR,
            "Reserved header size mismatch")
    require(header[510:512] == b"\x55\xaa",
            "Missing MBR signature")
    require(struct.unpack_from("<I", header, 440)[0]
            == int(disk_id, 16),
            "MBR disk identifier mismatch")

    for index, part in enumerate(parts):
        offset = 446 + index * 16
        status = header[offset]
        kind = header[offset + 4]
        start, size = struct.unpack_from(
            "<II", header, offset + 8
        )

        require(status in (0, 128),
                "Invalid MBR boot flag")
        require(bool(status)
                == bool(part.get("bootable", False)),
                "MBR boot flag mismatch")
        require(kind == int(part["type"], 16),
                "MBR partition type mismatch")
        require(start == part["start"]
                and size == part["size"],
                "MBR partition geometry mismatch")

    require(header[478:510] == bytes(32),
            "Unexpected additional MBR entries")

    target_sectors = target_bytes // SECTOR
    new_root_sectors = root_bytes // SECTOR
    end_sector = root_start + new_root_sectors

    require(new_root_sectors <= root_size,
            "Root expansion is not supported")
    require(target_sectors <= 2 ** 32,
            "Target exceeds supported MBR capacity")
    require(end_sector <= 2 ** 32,
            "Partition exceeds MBR address range")
    require(end_sector + reserve_bytes // SECTOR
            <= target_sectors,
            "Target capacity is insufficient")

    return {
        "format_version": 1,
        "mode": "external-adaptive-restore",
        "disk_id": disk_id.lower(),
        "sector_size": SECTOR,
        "target_bytes": target_bytes,
        "header_bytes": len(header),
        "boot_start": boot_start,
        "boot_sectors": boot_size,
        "boot_type": boot["type"].lower(),
        "bootable": bool(boot.get("bootable", False)),
        "root_start": root_start,
        "root_type": root["type"].lower(),
        "root_bootable": bool(root.get("bootable", False)),
        "original_root_bytes": root_size * SECTOR,
        "root_bytes": root_bytes,
        "root_sectors": new_root_sectors,
        "end_sector_exclusive": end_sector,
        "unallocated_tail_bytes":
            target_bytes - end_sector * SECTOR,
        "physical_write": False,
    }


def main():
    parser = argparse.ArgumentParser(
        description=__doc__
    )
    parser.add_argument("--metadata", required=True, type=Path)
    parser.add_argument("--header", required=True, type=Path)
    parser.add_argument("--target-bytes", required=True, type=int)
    parser.add_argument("--root-bytes", required=True, type=int)
    parser.add_argument("--reserve-bytes", type=int, default=MIB)
    args = parser.parse_args()

    try:
        require(args.header.is_file(),
                "Header must be a regular file")
        require(args.metadata.is_file(),
                "Metadata must be a regular file")

        metadata = json.loads(args.metadata.read_text())
        header = args.header.read_bytes()

        result = plan_geometry(
            metadata,
            header,
            args.target_bytes,
            args.root_bytes,
            args.reserve_bytes,
        )
    except (ValueError, KeyError, TypeError, OSError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
