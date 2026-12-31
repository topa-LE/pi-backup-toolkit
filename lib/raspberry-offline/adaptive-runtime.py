#!/usr/bin/env python3
"""Monitor workspace capacity while running an unprivileged command."""

import argparse
import os
import signal
import subprocess
import sys
import time
from pathlib import Path


DEFAULT_RESERVE = 5 * 1024**3
MIN_RESERVE = 1024**3


class WorkspaceError(RuntimeError):
    pass


def available_bytes(directory):
    stats = os.statvfs(directory)
    return stats.f_bavail * stats.f_frsize


def check_capacity(directory, reserve):
    available = available_bytes(directory)
    if available < reserve:
        raise WorkspaceError(
            f"Workspace reserve breached: "
            f"available={available}, reserve={reserve}"
        )
    return available


def terminate_group(process):
    try:
        os.killpg(process.pid, signal.SIGTERM)
    except ProcessLookupError:
        process.wait()
        return

    deadline = time.monotonic() + 2.0

    while time.monotonic() < deadline:
        process.poll()
        try:
            os.killpg(process.pid, 0)
        except ProcessLookupError:
            break
        time.sleep(0.05)
    else:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass

    process.wait(timeout=5)


def run_guarded(directory, command,
                reserve=DEFAULT_RESERVE, interval=0.25):
    directory = Path(directory).resolve(strict=True)

    if not directory.is_dir():
        raise WorkspaceError("Invalid workspace directory")

    if reserve < MIN_RESERVE:
        raise WorkspaceError("Reserve must be at least 1 GiB")

    if not command:
        raise WorkspaceError("Missing command")

    if not 0.05 <= interval <= 5.0:
        raise WorkspaceError("Invalid monitoring interval")

    initial = check_capacity(directory, reserve)

    print(f"WORKSPACE_INITIAL_BYTES={initial}", flush=True)
    print(f"WORKSPACE_RESERVE_BYTES={reserve}", flush=True)

    process = subprocess.Popen(
        command,
        cwd=directory,
        stdin=subprocess.DEVNULL,
        start_new_session=True,
    )

    try:
        while True:
            check_capacity(directory, reserve)

            result = process.poll()

            if result is not None:
                if result != 0:
                    raise WorkspaceError(
                        f"Child command failed: exit={result}"
                    )

                try:
                    os.killpg(process.pid, 0)
                except ProcessLookupError:
                    pass
                else:
                    raise WorkspaceError(
                        "Unexpected remaining child processes"
                    )

                final = check_capacity(directory, reserve)
                print(f"WORKSPACE_FINAL_BYTES={final}", flush=True)
                print("RUNTIME_STATUS=PASS", flush=True)
                return

            time.sleep(interval)

    except BaseException:
        terminate_group(process)
        raise


def interrupted(signum, frame):
    raise WorkspaceError(f"Interrupted by signal {signum}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workspace", required=True)
    parser.add_argument("--reserve", type=int,
                        default=DEFAULT_RESERVE)
    parser.add_argument("--interval", type=float, default=0.25)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()

    command = args.command
    if command and command[0] == "--":
        command = command[1:]

    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGINT, interrupted)

    try:
        run_guarded(
            args.workspace,
            command,
            args.reserve,
            args.interval,
        )
    except (WorkspaceError, OSError, subprocess.SubprocessError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        print("RUNTIME_STATUS=FAIL", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
