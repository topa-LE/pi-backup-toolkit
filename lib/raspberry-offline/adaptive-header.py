#!/usr/bin/env python3
"""Generate a validated adaptive MBR header without disk writes."""

import argparse
import copy
import importlib.util
import json
import os
import stat
import struct
import sys
from pathlib import Path


def load_geometry():
    path = Path(__file__).resolve().with_name(
        "adaptive-geometry.py"
    )
    spec = importlib.util.spec_from_file_location(
        "adaptive_geometry", path
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def generate_header(metadata, header, target_bytes,
                    root_bytes, reserve_bytes=1048576):
    geometry = load_geometry()

    plan = geometry.plan_geometry(
        metadata, header, target_bytes,
        root_bytes, reserve_bytes
    )

    result = bytearray(header)

    original_size = struct.unpack_from(
        "<I", header, 474
    )[0]

    new_size = plan["root_sectors"]

    if new_size != original_size:
        # Saturated legacy CHS end address.
        # Modern Linux uses the LBA start and size.
        result[467:470] = b"\xfe\xff\xff"

        # Second primary MBR entry, LBA sector count.
        struct.pack_into("<I", result, 474, new_size)

    adjusted = copy.deepcopy(metadata)
    adjusted["partitiontable"]["partitions"][1]["size"] = new_size

    verified = geometry.plan_geometry(
        adjusted, bytes(result), target_bytes,
        root_bytes, reserve_bytes
    )

    if verified["root_sectors"] != new_size:
        raise ValueError("Adjusted geometry mismatch")

    allowed = set(range(467, 470)) | set(range(474, 478))

    if any(
        old != new and index not in allowed
        for index, (old, new) in enumerate(zip(header, result))
    ):
        raise ValueError("Unexpected header modification")

    if len(result) != len(header):
        raise ValueError("Header length changed")

    return bytes(result), plan


def read_regular(path):
    if path.is_symlink() or not path.is_file():
        raise ValueError(f"Invalid input file: {path}")
    return path.read_bytes()


def write_new_file(path, data):
    flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL
    flags |= getattr(os, "O_NOFOLLOW", 0)

    fd = os.open(path, flags, 0o600)

    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            raise ValueError("Output must be a regular file")

        with os.fdopen(fd, "wb", closefd=False) as output:
            output.write(data)
            output.flush()
            os.fsync(output.fileno())
    finally:
        os.close(fd)


def main():
    parser = argparse.ArgumentParser(description=__doc__)

    parser.add_argument("--metadata", required=True, type=Path)
    parser.add_argument("--header", required=True, type=Path)
    parser.add_argument("--target-bytes", required=True, type=int)
    parser.add_argument("--root-bytes", required=True, type=int)
    parser.add_argument("--reserve-bytes", type=int, default=1048576)
    parser.add_argument("--output", required=True, type=Path)

    args = parser.parse_args()

    try:
        metadata = json.loads(read_regular(args.metadata))
        header = read_regular(args.header)

        result, plan = generate_header(
            metadata, header,
            args.target_bytes,
            args.root_bytes,
            args.reserve_bytes,
        )

        write_new_file(args.output, result)

        print(json.dumps(plan, indent=2, sort_keys=True))
        print("HEADER_GENERATION=PASS")
        print("PHYSICAL_WRITE=FALSE")

    except (ValueError, KeyError, TypeError, OSError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
