#!/usr/bin/env python3
"""Check Preview notes and affected replays early. Serialize cooperating jobs on the same release account."""
import argparse
import contextlib
import fcntl
import json
import uuid
import os
from pathlib import Path
import re
import subprocess
import sys
import time

from release import LocalReleaseOperations, ReleaseError
from gate_evidence import test_suite_names

ROOT = Path(__file__).resolve().parents[2]


@contextlib.contextmanager
def account_slot(label, directory=None):
    folder = directory or Path.home() / "Library/Caches/LungfishRelease"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = folder / "verification.lock"
    with os.fdopen(os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600), "r+") as handle:
        started = time.monotonic()
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print(f"Waiting for {handle.readline().strip() or 'another verification job'}", flush=True)
            fcntl.flock(handle, fcntl.LOCK_EX)
        handle.seek(0)
        handle.truncate()
        handle.write(f"{label} (pid {os.getpid()})\n")
        handle.flush()
        print(f"{label} acquired the test account after {time.monotonic() - started:.1f}s", flush=True)
        yield handle.fileno()


def affected_replays(root, base, requested):
    # Source edits can affect tests whose files did not change. The reviewer
    # names those families explicitly in addition to any changed replay classes.
    names = set(requested)
    if base:
        diff = subprocess.check_output(["git", "diff", "--name-only", "--no-renames", "-z", "--end-of-options",
                                        base, "HEAD", "--", "Tests"], cwd=root)
        for raw in diff.split(b"\0"):
            path = Path(os.fsdecode(raw))
            if path.suffix == ".swift" and (root / path).is_file():
                suites = test_suite_names((root / path).read_text())
                names.update(name for name in suites if name.endswith("ReplayTests"))
    if any(not re.fullmatch(r"[A-Za-z]\w*ReplayTests", name) for name in names):
        raise ValueError("Give each --replay a Swift replay test class name")
    return sorted(names)


def check_replays(result, names):
    ran = set()
    for attempt in result["attempts"]:
        if attempt["role"] != "authoritative":
            continue
        for harness in attempt["harnesses"].values():
            for name in set(harness["completedTests"]) - set(harness["skippedTests"]):
                ran.add(name.split("/", 1)[0].split(".")[-1])
    missing = sorted(set(names) - ran)
    if missing:
        raise ValueError("No executed cases for " + ", ".join(missing))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    tasks = parser.add_subparsers(dest="task", required=True)
    early = tasks.add_parser("preflight")
    early.add_argument("--base", help="Previous tag or integration base for changed replay classes")
    early.add_argument("--replay", action="append", default=[], help="Also check this affected class")
    serial = tasks.add_parser("exclusive", help="Queue one foreground verification command on this account")
    serial.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args(argv)
    if args.task == "exclusive":
        command = args.command
        if command[:1] == ["--"]:
            command = command[1:]
        if not command or "--bg" in command:
            parser.error("Supply one foreground command after --")
        label = " ".join(Path(part).name for part in command[:2])
    else:
        try:
            LocalReleaseOperations.validate_notes(ROOT, "preview")
            names = affected_replays(ROOT, args.base, args.replay)
        except (ReleaseError, ValueError, subprocess.CalledProcessError) as error:
            parser.error(str(error))
        print("Preview notes passed", flush=True)
        if not names:
            print("No affected replay classes selected. The release replay requirement still applies.")
            return 0
        print("Early replay selection:", ", ".join(names), flush=True)
        pattern = r"^[A-Za-z0-9_]+\.(?:" + "|".join(names) + r")/"
        evidence = ROOT / ".build/gate-logs" / ("preflight-" + uuid.uuid4().hex)
        command = ["bash", "scripts/full-suite-gate.sh", "--filter", pattern, "--quiet",
                   "--evidence-dir", str(evidence)]
        label = "affected replays"
    with account_slot(label) as lock:
        status = subprocess.run(command, cwd=ROOT, pass_fds=(lock,), check=False).returncode
        if status == 0 and args.task == "preflight":
            try:
                check_replays(json.loads((evidence / "gate.result.json").read_text()), names)
            except (OSError, KeyError, ValueError, TypeError) as error:
                parser.error(str(error))
        return status


if __name__ == "__main__":
    sys.exit(main())
