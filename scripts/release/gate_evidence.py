#!/usr/bin/env python3
"""One fail-closed result model for local gates and candidate-bound evidence.

SwiftPM emits XCTest xUnit only for --parallel. Serial runs therefore
require each discovered case's explicit terminal record and the outer suite's
completion summary. Swift Testing uses its ABI v0 JSON event stream in both
modes. Unknown/missing output never implies success.
"""
from __future__ import annotations

import argparse
from contextlib import redirect_stdout, redirect_stderr
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import stat
import subprocess
import sys
import time
import unittest
import xml.etree.ElementTree as ET

RELEASE_DIR = Path(__file__).resolve().parent
if str(RELEASE_DIR) not in sys.path:
    sys.path.insert(0, str(RELEASE_DIR))
from swiftpm_build import build_options


class EvidenceError(ValueError):
    pass


def canonical(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode()


def write_json(path, value):
    with Path(path).open("xb") as handle:
        handle.write(canonical(value))


def now():
    return datetime.now(timezone.utc).isoformat()


def file_record(path, root):
    path, root = Path(path), Path(root)
    relative = path.relative_to(root)
    if root.is_symlink():
        raise EvidenceError("gate evidence directory is a symlink")
    current = root
    for part in relative.parts:
        current = current / part
        if current.is_symlink():
            raise EvidenceError("gate evidence contains a symlink")
    before = path.stat()
    if not stat.S_ISREG(before.st_mode):
        raise EvidenceError("gate evidence must be a regular file")
    digest = hashlib.sha256()
    with os.fdopen(os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)), "rb") as handle:
        opened = os.fstat(handle.fileno())
        if (opened.st_ino, opened.st_dev) != (before.st_ino, before.st_dev):
            raise EvidenceError("gate evidence changed while opening")
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    after = path.stat()
    if (before.st_ino, before.st_size, before.st_mtime_ns) != (after.st_ino, after.st_size, after.st_mtime_ns):
        raise EvidenceError("gate evidence changed while hashing")
    return {"path": relative.as_posix(), "sha256": digest.hexdigest(), "sizeBytes": before.st_size}


def source_identity(root):
    def git(*args):
        result = subprocess.run(["git", *args], cwd=root, capture_output=True, check=False)
        return result.stdout if result.returncode == 0 else b""
    commit = git("rev-parse", "HEAD").decode().strip()
    status = git("status", "--porcelain", "--untracked-files=all")
    digest = hashlib.sha256(git("diff", "--binary", "HEAD"))
    digest.update(status)
    for raw in git("ls-files", "--others", "--exclude-standard", "-z").split(b"\0"):
        if raw:
            path = Path(root) / os.fsdecode(raw)
            digest.update(raw)
            digest.update(os.fsencode(os.readlink(path)) if path.is_symlink() else path.read_bytes())
    return {"commit": commit, "clean": bool(commit) and not status, "worktreeSha256": digest.hexdigest()}


def runtime_identity():
    return {"pythonExecutable": sys.executable, "pythonVersion": sys.version,
            "platform": platform.platform(), "architecture": platform.machine(),
            "developerDirectory": os.environ.get("DEVELOPER_DIR"),
            "storageRoot": os.environ.get("LUNGFISH_STORAGE_ROOT"),
            "path": os.environ.get("PATH"),
            "requireTools": os.environ.get("LUNGFISH_REQUIRE_TOOLS", "0")}


def _descendant_pids(root_pid):
    """All live descendants of root_pid, by a parent/child walk over `ps`.

    Independent of process group membership, so it also finds a child that
    started its own session (as each `swift test --parallel` xctest worker
    does) or that was reparented to PID 1 after its immediate parent exited.
    """
    try:
        listing = subprocess.run(["ps", "-Ao", "pid=,ppid="], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return []
    children_by_parent = {}
    for line in listing.stdout.splitlines():
        parts = line.split()
        if len(parts) != 2:
            continue
        try:
            pid, ppid = int(parts[0]), int(parts[1])
        except ValueError:
            continue
        children_by_parent.setdefault(ppid, []).append(pid)
    descendants = []
    queue = [root_pid]
    seen = {root_pid}
    while queue:
        parent = queue.pop()
        for child in children_by_parent.get(parent, []):
            if child not in seen:
                seen.add(child)
                descendants.append(child)
                queue.append(child)
    return descendants


def _kill_descendant_tree(root_pid, sig):
    for pid in _descendant_pids(root_pid):
        try:
            os.kill(pid, sig)
        except ProcessLookupError:
            pass


def _pid_exists(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def _surviving_pids(pids, wait_seconds=5):
    """Those of `pids` that still exist after waiting up to wait_seconds for them to exit. A hung tree that the kill did
    not remove shows here (a process in uninterruptible I/O ignores SIGKILL until its call returns)."""
    deadline = time.monotonic() + wait_seconds
    alive = [pid for pid in pids if _pid_exists(pid)]
    while alive and time.monotonic() < deadline:
        time.sleep(0.1)
        alive = [pid for pid in alive if _pid_exists(pid)]
    return alive


def _hang_snapshot(root_pid, descendants):
    """What a person needs to explain a hang, taken before anything is signaled: the load of the Mac and a `ps` listing
    of the hung process and its descendants (QA ruling 2 on FULL2, Backlog 4)."""
    try:
        load = " ".join(f"{value:.2f}" for value in os.getloadavg())
    except OSError:
        load = "unavailable"
    try:
        listing = subprocess.run(
            ["ps", "-o", "pid=,ppid=,state=,etime=,pcpu=,rss=,command=", "-p", ",".join(str(p) for p in [root_pid, *descendants])],
            capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        listing = "unavailable\n"
    return ("load average: " + load + "\n"
            "pid ppid state etime pcpu rss(KB) command, of the hung process and its descendants before the kill\n" + listing)


def command_record(argv, root, directory, name, *, split=False, timeout_seconds=None, env=None):
    """Retain the actual exit, including a watchdog termination; never promote it.

    `timeout_seconds`, when given, is an overall wall-clock budget:
    a hung process (for example a cancellation test whose subject leaves a
    live child that ignores SIGTERM, so the harness never observes exit)
    would otherwise stall the gate forever, reading as "still running"
    rather than as a red result. On expiry the process GROUP is killed
    (SIGTERM, then SIGKILL if it does not exit promptly), and every
    descendant PID still alive (by parent/child walk, independent of process
    group) is also SIGKILLed directly: `swift test --parallel` starts each
    per-class xctest worker in its OWN new session/process group, so a
    worker that is itself hung (confirmed live:
    CLIImportRunnerTests/testCancelTerminatesCLIProcessTree leaves a grandchild
    that traps SIGTERM) is not reachable through the outer process's group
    alone. The record's ``intervention`` is set to ``"timeout"``. Still
    best-effort, not a guarantee: a descendant that reparents to PID 1
    between the walk and the kill could be missed (see ProcessTreeTerminator for
    the app-side process-tree cancellation contract this does not attempt
    to replace).

    While it waits with a bound, it reads what the log gains (`note_case_starts`), so a killed record also holds
    `runningCases`, each XCTest case that had started and not ended with the seconds it had run at the kill, measured
    from the moment this runner first read its start line (GATE-TIMEOUT-NAMES-CASE).
    """
    started, tick = now(), time.monotonic()
    intervention, survivors = None, []
    running, read, pending, killed_at = {}, 0, "", None
    log = directory / (name + ".log")
    stderr = directory / (name + ".stderr.log") if split else None
    with log.open("xb") as output:
        error = stderr.open("xb") if stderr else None
        try:
            process = subprocess.Popen(argv, cwd=root, stdout=output,
                                       stderr=error if error else subprocess.STDOUT,
                                       start_new_session=True, env=env)
            next_watchdog = time.monotonic()
            intervention = None
            while process.poll() is None:
                if timeout_seconds is not None:
                    read, pending = note_case_starts(log, read, pending, running, time.monotonic() - tick)
                if timeout_seconds is not None and time.monotonic() - tick >= timeout_seconds:
                    intervention = "timeout"
                    killed_at = time.monotonic() - tick
                    # Snapshot descendants before signaling anything: once the
                    # direct child exits, `ps`'s ppid chain to any
                    # already-reparented-to-PID-1 grandchild is still intact
                    # right now, but a second walk after the group is dead
                    # would need to search the whole process table by PID
                    # instead. Sending signals to PIDs collected here is safe
                    # even if some have already exited by then (ESRCH is
                    # swallowed).
                    descendants = _descendant_pids(process.pid)
                    snapshot = _hang_snapshot(process.pid, descendants)
                    try:
                        os.killpg(process.pid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    for pid in descendants:
                        try:
                            os.kill(pid, signal.SIGTERM)
                        except ProcessLookupError:
                            pass
                    try:
                        process.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        pass
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
                    # Re-walk: a worker that started its own session/process
                    # group (every `swift test --parallel` xctest worker
                    # does) is not reached by the group kill above, so kill
                    # every descendant PID directly too, whether or not it
                    # was already in the first snapshot.
                    _kill_descendant_tree(process.pid, signal.SIGKILL)
                    for pid in descendants:
                        try:
                            os.kill(pid, signal.SIGKILL)
                        except ProcessLookupError:
                            pass
                    try:
                        process.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        pass
                    # A hang is unexplained once its tree is gone, so keep the snapshot beside the log, and keep the
                    # pids that outlived the kill, since the full tier reruns a hung step only when none did. The root
                    # is checked too: it is not its own descendant, and one stuck in uninterruptible I/O outlives SIGKILL.
                    survivors = _surviving_pids([process.pid, *descendants])
                    try:
                        (directory / "hang-snapshot.txt").write_text(snapshot + (
                            "still alive after the kill: " + ", ".join(str(pid) for pid in survivors) + "\n"
                            if survivors else "every process of the hung tree was gone after the kill\n"))
                    except OSError:
                        pass
                    break
                # Xcode occasionally fails to reap an XCTest child. Terminate
                # the stuck parent and preserve intervention even if it traps TERM to exit zero.
                children = ""
                if time.monotonic() >= next_watchdog:
                    children = subprocess.run(["pgrep", "-P", str(process.pid)], capture_output=True, text=True).stdout
                    next_watchdog = time.monotonic() + 1
                for child in children.split():
                    state = subprocess.run(["ps", "-o", "state=,command=", "-p", child], capture_output=True, text=True).stdout.strip()
                    if state.startswith("Z") and "xctest" in state:
                        intervention = "terminated-unreaped-xctest-parent"
                        process.terminate()
                        try:
                            process.wait(timeout=5)
                        except subprocess.TimeoutExpired:
                            process.kill()
                try:
                    process.wait(timeout=0.1)
                except subprocess.TimeoutExpired:
                    pass
            status = process.returncode
        except OSError as error_value:
            output.write(str(error_value).encode())
            status = 127
        finally:
            if error:
                error.close()
    record = {"argv": argv, "cwd": str(root), "startedAt": started, "endedAt": now(),
              "wallTimeSeconds": time.monotonic() - tick, "exitStatus": status, "intervention": intervention,
              "files": [file_record(p, directory) for p in (log, stderr) if p is not None]}
    if intervention == "timeout":
        record["survivors"] = survivors
        record["runningCases"] = {case: round(killed_at - start, 3) for case, start in running.items()}
        usual = {case: seconds for case in running if (seconds := usual_case_seconds(root, case)) is not None}
        if usual:
            record["usualCases"] = usual
    return record


def events(path):
    try:
        records = [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
        if any(r.get("version") != 0 or r.get("kind") not in ("test", "event") or not isinstance(r.get("payload"), dict) for r in records):
            raise EvidenceError("unsupported Swift Testing event schema")
        return records
    except (OSError, ValueError, AttributeError) as error:
        raise EvidenceError("missing or malformed Swift Testing events") from error


def swift_tests(records):
    tests = [r["payload"].get("id") for r in records if r["kind"] == "test" and r["payload"].get("kind") == "function"]
    if any(not isinstance(test, str) or not test for test in tests):
        raise EvidenceError("Swift Testing function identity is malformed")
    if len(tests) != len(set(tests)):
        raise EvidenceError("duplicate Swift Testing function metadata")
    return set(tests)


SWIFT_TEST_NAME = re.compile(r"^[^\s/]+(?:/[^\s/]+)+\([^/\r\n]*\)$")
SWIFT_SOURCE_LOCATION = re.compile(r"/[^/\r\n]+\.swift:[1-9][0-9]*:[1-9][0-9]*$")
OBJC_DUPLICATE_CLASS = re.compile(
    r"objc\[[0-9]+\]: Class \S+ is implemented in both .+ \(0x[0-9a-fA-F]+\) and .+ "
    r"\(0x[0-9a-fA-F]+\)\. This may cause spurious casting failures and mysterious crashes\. "
    r"One of the duplicates must be removed or renamed\."
)


def canonical_swift_test(test):
    if not isinstance(test, str):
        raise EvidenceError("Swift Testing function identity is malformed")
    location = SWIFT_SOURCE_LOCATION.search(test)
    canonical = test[:location.start()] if location else test
    if SWIFT_TEST_NAME.fullmatch(canonical) is None:
        raise EvidenceError("Swift Testing function identity is malformed")
    return canonical


def discovered_swift_tests(log_path, event_path):
    try:
        lines = Path(log_path).read_text(encoding="utf-8").splitlines()
    except (OSError, UnicodeError) as error:
        raise EvidenceError("missing or malformed Swift Testing discovery output") from error
    discovered = []
    for line in lines:
        if SWIFT_TEST_NAME.fullmatch(line):
            discovered.append(line)
        elif OBJC_DUPLICATE_CLASS.fullmatch(line) is None:
            raise EvidenceError("unrecognized Swift Testing discovery output")
    if len(discovered) != len(set(discovered)):
        raise EvidenceError("duplicate Swift Testing discovery identifier")
    event_runtime = swift_tests(events(event_path))
    event_canonical = [canonical_swift_test(test) for test in event_runtime]
    if len(event_canonical) != len(set(event_canonical)):
        raise EvidenceError("Swift Testing discovery runtime identity is ambiguous")
    event_discovery = set(event_canonical)
    if event_discovery and event_discovery != set(discovered):
        raise EvidenceError("Swift Testing discovery outputs disagree")
    return set(discovered)


def selected(tests, include, exclude):
    return sorted(t for t in tests if (not include or re.search(include, t)) and (not exclude or not re.search(exclude, t)))


def harness_result(selection, completed, skipped, failures, completion, evidence):
    missing = sorted(set(selection) - set(completed) - set(skipped))
    unexpected = sorted((set(completed) | set(skipped)) - set(selection))
    return {"selected": len(selection), "executed": len(set(completed) - set(skipped)),
            "skipped": len(set(skipped)), "failures": len(failures),
            "selectedTests": selection, "completedTests": sorted(completed),
            "skippedTests": sorted(skipped), "failedTests": sorted(failures),
            "missingTests": missing, "unexpectedTests": unexpected,
            "completed": (completion or not selection) and not missing and not unexpected,
            "completionEvidence": evidence}


def analyze_attempt(directory, command, selection, parallel, require_tools):
    log = (directory / command["files"][0]["path"]).read_text(errors="replace")
    completed, skipped, failed = set(), set(), set()
    xml = directory / "xctest.xml"
    errors = []
    if command.get("intervention") is not None:
        errors.append("runner required watchdog intervention")
    terminal_records = re.findall(r"Test Case '-\[([^ ]+) (.*?)\]' (passed|failed|skipped)(?: |$)", log)
    logged_completed = {suite + "/" + test for suite, test, _ in terminal_records}
    if len(logged_completed) != len(terminal_records):
        errors.append("duplicate XCTest terminal records")
    if parallel:
        completion = False
        try:
            tree = ET.parse(xml)
            for case in tree.iter("testcase"):
                name = case.attrib["classname"] + "/" + case.attrib["name"]
                if name in completed:
                    errors.append("duplicate XCTest xUnit case")
                completed.add(name)
                if case.find("failure") is not None or case.find("error") is not None:
                    failed.add(name)
                if case.find("skipped") is not None:
                    skipped.add(name)
            completion = completed == logged_completed
        except (OSError, ET.ParseError, KeyError):
            if selection["xctest"]:
                errors.append("missing or malformed XCTest xUnit")
        evidence = "xunit"
    else:
        for suite, test, outcome in terminal_records:
            name = suite + "/" + test
            completed.add(name)
            if outcome == "failed":
                failed.add(name)
            if outcome == "skipped":
                skipped.add(name)
        # The Swift Build engine runs one xctest process per test bundle, and
        # each prints its own outer "Selected tests"/"All tests" summary
        # followed by that bundle's total. Sum the total that follows every
        # outer summary (a bundle with no selected tests contributes 0), and
        # require every outer suite that started to have finished, so a
        # crashed bundle can never read as complete.
        outer_started = len(re.findall(r"Test Suite '(?:All tests|Selected tests)' started", log))
        outer_totals = re.findall(
            r"Test Suite '(?:All tests|Selected tests)' (?:passed|failed)[^\n]*\n\s*Executed (\d+) tests?, with", log)
        completion = (bool(outer_totals) and outer_started <= len(outer_totals)
                      and sum(int(total) for total in outer_totals) == len(completed))
        evidence = "explicit-case-records-and-outer-suite-summary"
    skipped.update(suite + "/" + test for suite, test, outcome in terminal_records if outcome == "skipped")
    xctest = harness_result(selection["xctest"], completed, skipped, failed, completion, evidence)
    completed, skipped, failed = set(), set(), set()
    completion = False
    try:
        records = events(directory / "swift-testing.jsonl")
        function_ids = swift_tests(records)
        runtime_to_canonical = {}
        canonical_to_runtime = {}
        for runtime_test in function_ids:
            canonical_test = canonical_swift_test(runtime_test)
            if canonical_test in canonical_to_runtime and canonical_to_runtime[canonical_test] != runtime_test:
                raise EvidenceError("Swift Testing runtime identity is ambiguous")
            runtime_to_canonical[runtime_test] = canonical_test
            canonical_to_runtime[canonical_test] = runtime_test
        selected_functions = set(selection["swift-testing"])
        unexpected_metadata = set(canonical_to_runtime) - selected_functions
        if unexpected_metadata:
            errors.append("Swift Testing executed unexpected functions")
        suite_ids = {r["payload"].get("id") for r in records
                     if r["kind"] == "test" and r["payload"].get("kind") == "suite"
                     and isinstance(r["payload"].get("id"), str)}
        started, terminals = set(), set()
        active = False
        session_started, session_terminals = set(), set()
        run_starts = run_ends = 0
        for r in records:
            if r["kind"] != "event":
                continue
            payload = r["payload"]
            kind, test = payload.get("kind"), payload.get("testID")
            if kind == "runStarted":
                if active:
                    errors.append("overlapping Swift Testing runs")
                else:
                    active = True
                    session_started, session_terminals = set(), set()
                run_starts += 1
            elif kind == "runEnded":
                if not active:
                    errors.append("Swift Testing run ended without starting")
                else:
                    if session_started - session_terminals:
                        errors.append("Swift Testing run ended with unfinished functions")
                    active = False
                run_ends += 1
            elif kind in ("testStarted", "testEnded", "testSkipped"):
                if not active:
                    errors.append("Swift Testing function event occurred outside a run")
                canonical_test = runtime_to_canonical.get(test)
                if canonical_test is None:
                    if kind == "testSkipped" and test in suite_ids:
                        descendants = {selected for selected in selected_functions
                                       if selected == test or selected.startswith(str(test) + "/")}
                        if descendants & terminals:
                            errors.append("duplicate Swift Testing function terminal")
                        terminals.update(descendants)
                        session_terminals.update(descendants)
                        skipped.update(descendants)
                        continue
                    if test in suite_ids or any(isinstance(test, str) and test.startswith(runtime + "/") for runtime in function_ids):
                        continue
                    errors.append("Swift Testing event has no function or suite metadata")
                    continue
                if kind == "testStarted":
                    if canonical_test in started:
                        errors.append("duplicate Swift Testing function start")
                    started.add(canonical_test)
                    session_started.add(canonical_test)
                else:
                    if canonical_test in terminals:
                        errors.append("duplicate Swift Testing function terminal")
                    if kind == "testEnded" and canonical_test not in started:
                        errors.append("Swift Testing function ended without starting")
                    terminals.add(canonical_test)
                    session_terminals.add(canonical_test)
                    if kind == "testEnded":
                        completed.add(canonical_test)
                    else:
                        skipped.add(canonical_test)
            elif kind == "issueRecorded":
                if not active:
                    errors.append("Swift Testing issue occurred outside a run")
                issue = payload.get("issue", {})
                if not issue.get("isKnown", False) and issue.get("isFailure", issue.get("severity") != "warning"):
                    failed.add(runtime_to_canonical.get(test, test or "<run>"))
            elif kind not in (None,):
                # Other ABI-v0 events are retained but do not change function
                # completion accounting.
                continue
        if active:
            errors.append("Swift Testing run did not end")
        completion = run_starts > 0 and run_starts == run_ends and not active and not (started - terminals)
    except EvidenceError as error:
        if selection["swift-testing"] or (directory / "swift-testing.jsonl").exists():
            errors.append(str(error))
    swift = harness_result(selection["swift-testing"], completed, skipped, failed, completion, "swift-testing-abi-v0-runEnded")
    if any(re.search(r"with [1-9][0-9]* failure|' failed \(|: error:|✘ Test run|recorded an issue", line) for line in log.splitlines() if not line.startswith("CoreData: error:")):
        errors.append("failure diagnostic in runner output")
    harnesses = {"xctest": xctest, "swift-testing": swift}
    if not sum(h["selected"] for h in harnesses.values()):
        errors.append("empty test selection")
    for name, h in harnesses.items():
        if not h["completed"] or h["failures"]:
            errors.append(name + " failed or incomplete")
        if require_tools and h["skipped"]:
            errors.append(name + " skipped tests under --require-tools")
    command["harnesses"] = harnesses
    command["errors"] = errors
    command["passed"] = command["exitStatus"] == 0 and not errors
    command["files"] += [file_record(p, directory) for p in (xml, directory / "swift-testing.jsonl") if p.exists()]
    return command


# Overall wall-clock budget (seconds) for the primary test-runner attempt,
# by tier. A hung test previously stalled the gate indefinitely
# instead of failing it; these are generous upper bounds meant to comfortably
# exceed a healthy run, not tuned lower-bound SLAs. The unit tier
# took ~26 min including one hang; under concurrent load on a shared
# machine (multiple worktrees building/testing at once) a clean run has
# been observed to take the full 30 min, so the budget has headroom above
# that. Tiers not listed here (custom filters, profiles) get no default and
# must pass --timeout-seconds explicitly to be bounded. The integration tier
# runs one attempt a class (below), and each start of the runner costs about
# 6 to 8 seconds (the diagnostic retries of 2026-10-09 and 2026-10-12 took 8
# to 30 seconds for 3 to 21 cases). Its budget covers a quiet run of the tier
# (78.0 minutes for 209 classes at the 2.12 candidate, step 7), one class that
# runs out its 15-minute bound and one phase of growth at the rate of 2.12
# (49.8 to 78.0 minutes, 28 minutes), about 121 minutes, with room above that
# for a build beside the tier (Phase 2.13 ruling QA-13.55).
# The full tier runs one serial process for each test bundle and has no class bound, so one hung test holds the
# run until this budget ends it. Its budget covers a quiet run of the tier, about 121 minutes at the Stable
# 2026.10.27 base. That is 56 minutes for every bundle before LungfishAppTests (21:37 to 22:34, 3,377 seconds), 63.4
# minutes for its 7,368 tests outside the class that hung (3,802 seconds, measured with a lane build beside the run),
# 3 seconds for the 79 LungfishAlignmentUITests tests and 68 seconds for the 1,080 Swift Testing tests. It also covers
# one phase of growth at the integration tier's rate (28.0 over 78.0 minutes, 36 percent, 43 minutes) and the same
# room for a build beside the tier (29 over 121 minutes, 24 percent), about 204 minutes, rounded up to 210. The old 90
# minutes ended that run at 81 minutes of work, inside a hung test, and could never have held the tier (Phase 3.0 lane
# SERIAL-TIER).
DEFAULT_TIER_TIMEOUT_SECONDS = {
    "smoke": 5 * 60,
    "unit": 45 * 60,
    "unit-target": 45 * 60,
    "integration": 150 * 60,
    "conformance": 90 * 60,
    "full": 210 * 60,
}

# The bound (seconds) for each class of a serial run, by tier (Phase 2.11 Q65,
# panel decision S1). A serial run with a class bound, from this table or from
# --class-timeout-seconds, runs every class of its selection as its own
# authoritative attempt with its own timeout. A class that hangs is killed with
# its process tree and named, and the next class still runs, where one attempt
# for the whole selection lost every later class to the hang (R5,
# ProjectFilesystemWindowOwnershipTests in 2.10). The tier budget above still
# bounds the whole run, and a class that would start after it is spent does not
# run and is named. A diagnostic retry would add nothing, since each class
# already ran alone.
DEFAULT_CLASS_TIMEOUT_SECONDS = {
    "integration": 15 * 60,
}

# The full tier (Phase 3.1 ruling QA-RELEASE-LOOP, question 2). full-suite-gate.sh passes its list FULL_TIER_BUNDLES,
# in order, as --full-tier-bundle. Each bundle runs as its own authoritative attempt, its .xctest run directly by
# xctest with no -XCTest list, because in serial mode SwiftPM turns a --filter into one comma-separated argument (728,573
# bytes for the 7,388 tests of LungfishAppTests in full-5, 69 percent of ARG_MAX on galah). Swift Testing runs last as
# the bundle "swift-testing". A bundle that hangs is killed with its process tree and named, and the next bundle still
# runs. The tier budget above bounds the whole run, and a bundle that would start after it is spent does not run and is
# named. A bundle's bound is twice its time in full-5, the full tier of 2026-10-28 on 2aab8bf5d (the time each bundle's
# outer suite printed in primary/runner.log of gate-20261028-075143-2aab8bf5d-13859 in the phase-3-0 worktree), rounded
# up to 5 minutes, with a floor of 10 minutes. Swift Testing's 68 seconds are its time in the serial scan of 2026-10-27
# (the budget note above). A new test target needs its measured time here before the full tier runs it.
# LungfishRNASeqUITests is the 0.469 seconds that its outer suite printed for 6 tests in the RS-UI-KIND run of
# 2026-11-18, so the 10 minute floor bounds it.
# The LungfishWorkflowTests figure is its time in one green full tier, 2,496.4 seconds in bundle-04 of
# gate-20261123-075542-eb9b36a38-26850 (commit eb9b36a38, 23 attempts, all passed). The outer suite printed
# "in 2493.314 (2496.355) seconds" at runner.log:18199, and gate.result.json says 2,496.8. Either reading gives the same
# bound, 5,100 seconds. The figure of 2,341.8 that stood here came from timestamps in the red tiers of 2026-11-22.
SWIFT_TESTING_BUNDLE = "swift-testing"
FULL_TIER_MEASURED_SECONDS = {
    "LungfishAppTests": 2647.984, "LungfishCLITests": 1285.178, "LungfishAppViewTests": 63.079,
    "LungfishAppWorkflowTests": 8.995, "LungfishWorkflowTests": 2496.4, "LungfishIOTests": 130.203,
    "LungfishCoreTests": 92.419, "LungfishOperationsTests": 104.707, "LungfishGenotypeUITests": 288.232,
    "LungfishKitTests": 44.181, "LungfishIntegrationTests": 11.370, "LungfishTaxTriageUITests": 12.244,
    "LungfishTwelveSUITests": 16.012, "LungfishRNASeqUITests": 0.469, "LungfishExecutorTests": 51.378,
    "LungfishAlignmentUITests": 1.102,
    "LungfishEsVirituUITests": 4.438, "LungfishPortableTests": 0.119, "LungfishPhylogeneticsUITests": 4.596,
    "LungfishAssemblyUITests": 2.062, "LungfishNvdUITests": 5.894, "LungfishNaoMgsUITests": 180.871,
    SWIFT_TESTING_BUNDLE: 68.0,
}


def full_tier_bound(seconds):
    """Twice a measured time, rounded up to whole 5 minutes, and never under 10 minutes."""
    return max(10 * 60, math.ceil(2 * seconds / (5 * 60)) * 5 * 60)


FULL_TIER_BUNDLE_TIMEOUT_SECONDS = {bundle: full_tier_bound(seconds)
                                    for bundle, seconds in FULL_TIER_MEASURED_SECONDS.items()}
# Use the existing floor until the new UI bundle has an observed serial time.
FULL_TIER_BUNDLE_TIMEOUT_SECONDS.setdefault("LungfishPangenomeUITests", 10 * 60)


def serial_class(test):
    """The class of an XCTest case or the suite of a Swift Testing function."""
    return test.split("/", 1)[0]


def test_bundle(test):
    """The bundle (the SwiftPM test target) of an XCTest case or a Swift Testing function."""
    return test.split(".", 1)[0]


def plan_full_tier(order, bundles, selection):
    """The attempts of a full-tier run, in the order of FULL_TIER_BUNDLES. A whole run takes every bundle and then the
    Swift Testing harness. A run of named bundles (--bundles) takes those bundles, then the Swift Testing functions of
    each, or the whole harness when it names swift-testing. Refuses an order the bound table or the discovery cannot
    hold, so a test target can neither go unrun nor run without a bound."""
    if (not order or len(set(order)) != len(order) or SWIFT_TESTING_BUNDLE in order
            or any(not isinstance(bundle, str) or not re.fullmatch(r"[A-Za-z0-9_]+", bundle) for bundle in order)):
        raise EvidenceError("FULL_TIER_BUNDLES must name each test bundle once")
    unbounded = [bundle for bundle in [*order, SWIFT_TESTING_BUNDLE] if bundle not in FULL_TIER_BUNDLE_TIMEOUT_SECONDS]
    if unbounded:
        raise EvidenceError("FULL_TIER_BUNDLES names a bundle with no measured time in FULL_TIER_MEASURED_SECONDS, "
                            "so it has no bound: " + ", ".join(unbounded))
    outside = sorted({test_bundle(test) for tests in selection.values() for test in tests} - set(order))
    if outside:
        raise EvidenceError("discovered tests lie in bundles that FULL_TIER_BUNDLES does not name: " + ", ".join(outside))
    empty = [bundle for bundle in order if not any(test_bundle(test) == bundle for test in selection["xctest"])]
    if empty:
        raise EvidenceError("FULL_TIER_BUNDLES names bundles with no discovered XCTest test: " + ", ".join(empty))
    if bundles is not None:
        unknown = [bundle for bundle in bundles if bundle not in order and bundle != SWIFT_TESTING_BUNDLE]
        if not bundles or unknown or len(set(bundles)) != len(bundles):
            raise EvidenceError("--bundles must name bundles of FULL_TIER_BUNDLES or swift-testing, each once"
                                + (": " + ", ".join(unknown) if unknown else ""))
    run = list(order) if bundles is None else [b for b in [*order, SWIFT_TESTING_BUNDLE] if b in bundles]
    plan = [{"bundle": bundle, "harness": "xctest", "timeoutSeconds": FULL_TIER_BUNDLE_TIMEOUT_SECONDS[bundle]}
            for bundle in run if bundle != SWIFT_TESTING_BUNDLE]
    swift = FULL_TIER_BUNDLE_TIMEOUT_SECONDS[SWIFT_TESTING_BUNDLE]
    if bundles is None or SWIFT_TESTING_BUNDLE in run:
        if selection["swift-testing"]:
            plan.append({"bundle": SWIFT_TESTING_BUNDLE, "harness": "swift-testing", "filter": "", "timeoutSeconds": swift})
    else:
        plan += [{"bundle": bundle, "harness": "swift-testing", "filter": "^" + re.escape(bundle) + r"\.",
                  "timeoutSeconds": swift}
                 for bundle in run if any(test_bundle(test) == bundle for test in selection["swift-testing"])]
    return {"order": list(order), "bundles": run, "plan": plan, "budgetSeconds": None, "binPath": None,
            "timedOut": [], "unrun": []}


# Load flakes (docs/contracts/VERIFICATION-ORDER.md, rule "Timed-out waits"). full-suite-gate.sh lists in
# KNOWN_LOAD_FLAKES the tests that fail only under load and passes each as --load-flake. A listed test still runs
# in the primary attempt and is never skipped. When every failure of that attempt is a listed test and nothing else
# went wrong, each failed test runs once more alone (role "load-flake-rerun"), and the run is authorized when every
# rerun passes. A second failure leaves it red. validate_result re-derives this from the retained attempts, so a
# result cannot claim a clearance that its attempts do not show.
LOAD_FLAKE_RERUN_SECONDS = 10 * 60
LOAD_FLAKE_ID = re.compile(r"^[^\s/]+(?:/[^\s/]+)+$")


def load_flake_failures(authoritative, listed):
    """The failed tests of the authoritative attempts (the one primary attempt, or each bundle of a full-tier run)
    when every one is a listed load flake and nothing else went wrong in any attempt, else None. An attempt that
    passed adds nothing. In an attempt that failed, nothing else went wrong means a plain test failure exit with
    every selected test completed, and no error beyond the two that a failed test itself causes in analyze_attempt
    (a crash, a missing test, a hang, a skip under --require-tools or an unexplained diagnostic gives None)."""
    attempts = [authoritative] if isinstance(authoritative, dict) else list(authoritative)
    if not listed or not attempts:
        return None
    failed = set()
    for attempt in attempts:
        if attempt.get("passed") is True and attempt.get("exitStatus") == 0:
            continue
        one = _attempt_load_flake_failures(attempt, listed)
        if one is None:
            return None
        failed.update(one)
    return sorted(failed) or None


def _attempt_load_flake_failures(primary, listed):
    harnesses = primary.get("harnesses")
    if (not listed or not isinstance(harnesses, dict) or primary.get("exitStatus") != 1
            or primary.get("intervention") is not None):
        return None
    failed = sorted({test for h in harnesses.values() for test in h.get("failedTests", [])})
    explained = {"failure diagnostic in runner output"}
    explained |= {name + " failed or incomplete" for name, h in harnesses.items() if h.get("failures")}
    if (not failed or any(test not in listed for test in failed)
            or any(error not in explained for error in primary.get("errors", []))
            or any(not h.get("completed") or h.get("missingTests") or h.get("unexpectedTests")
                   for h in harnesses.values())):
        return None
    return failed


def validate_load_flake_reruns(result, attempts):
    """Check a run that claims a load flake clearance and return its authoritative attempts that failed, whose
    failures the reruns clear. The authoritative attempts come first, one primary attempt or, in a full-tier run,
    one a bundle, and every later attempt is a rerun. Any other shape cannot authorize a candidate."""
    listed = result.get("options", {}).get("loadFlakes")
    count = next((index for index, attempt in enumerate(attempts) if attempt.get("role") != "authoritative"),
                 len(attempts))
    authoritative, reruns = attempts[:count], attempts[count:]
    if (not isinstance(listed, list) or not authoritative or not reruns
            or (len(authoritative) > 1 and "bundleBound" not in result)
            or any(attempt.get("role") != "load-flake-rerun" for attempt in reruns)):
        raise EvidenceError("retried gate cannot authorize candidate")
    failed = load_flake_failures(authoritative, listed)
    if failed is None or len(reruns) != len(failed):
        raise EvidenceError("retried gate cannot authorize candidate")
    for test, rerun in zip(failed, reruns):
        alone = [name for h in rerun.get("harnesses", {}).values() for name in h.get("selectedTests", [])]
        if alone != [test]:
            raise EvidenceError("load flake rerun did not select its test alone")
    if not isinstance(result.get("loadFlakes"), dict) or result["loadFlakes"].get("failed") != failed:
        raise EvidenceError("load flake record differs from the retained attempts")
    return [attempt for attempt in authoritative if not (attempt.get("passed") is True and attempt.get("exitStatus") == 0)]


def class_filter(suite, selection_filter, discovered, chosen, exclude):
    """A --filter that selects, among the discovered tests, exactly the tests of one class that the
    run's selection holds. The class's own pattern serves when the selection takes the whole class,
    and the selection's pattern joins it as a lookahead when the selection takes part of it."""
    own = "^" + re.escape(suite) + "(/|$)"
    candidates = [own]
    if selection_filter:
        candidates.append("^(?=" + re.escape(suite) + "(?:/|$))(?=.*(?:" + selection_filter + "))")
    for pattern in candidates:
        if all(selected(tests, pattern, exclude) == chosen[harness] for harness, tests in discovered.items()):
            return pattern
    raise EvidenceError("no filter selects exactly the selected tests of " + suite)


def unfinished_tests(log):
    """XCTest cases that started and never ended in a runner log, the case a hung class was in."""
    terminal = {suite + "/" + test for suite, test in
                re.findall(r"Test Case '-\[([^ ]+) (.*?)\]' (?:passed|failed|skipped)(?: |$)", log, re.M)}
    started = re.findall(r"Test Case '-\[([^ ]+) (.*?)\]' started\.", log)
    return [suite + "/" + test for suite, test in started if suite + "/" + test not in terminal]


CASE_LINE = re.compile(r"Test Case '-\[([^ ]+) (.*?)\]' (started\.|passed|failed|skipped)")


def note_case_starts(log, offset, pending, running, elapsed):
    """Keeps in `running` each XCTest case of `log` that has started and not ended, with `elapsed`, the seconds on the
    runner's own clock when the runner first read its start line. It reads what the log gained after byte `offset` and
    returns the new offset and the last line, which has no end yet. A log that cannot be read adds nothing."""
    try:
        with log.open("rb") as stream:
            stream.seek(offset)
            chunk = stream.read()
    except OSError:
        return offset, pending
    *lines, pending = (pending + chunk.decode(errors="replace")).split("\n")
    for line in lines:
        found = CASE_LINE.search(line)
        if found is None:
            continue
        case = found.group(1) + "/" + found.group(2)
        if found.group(3) == "started.":
            running.setdefault(case, elapsed)
        else:
            running.pop(case, None)
    return offset + len(chunk), pending


def unfinished_where(result):
    """The words for the cases a killed run left unfinished. A case the runner timed carries the seconds it had run at the
    kill, so a bound that ran out in a case that had just started does not read as a hang. A case it did not time keeps
    its bare name, and a log that names none says so. A timed case also carries the seconds it usually takes (`usualCases`)
    when the newest green unit record holds them (GATE-TIMEOUT-USUAL-SECONDS)."""
    seconds, usual = result.get("runningCases") or {}, result.get("usualCases") or {}

    def named(case):
        if case not in seconds:
            return case
        return f"{case} (running for {seconds[case]:.1f} s" + (f", usually {usual[case]:.1f} s)" if case in usual else ")")

    return ", ".join(named(case) for case in result.get("unfinishedTests") or []) or "a case the log does not name"


def usual_case_seconds(root, case, logs=None):
    """The seconds `case` ("Suite/test") took in the newest green unit-tier record under the gate-log folders, read from
    the `passed (N seconds)` line of the runner log that record names, or None when no green record holds the case. The
    green verdict is `unit_result_status`, the one predicate that inheritance uses."""
    suite, _, test = case.partition("/")
    passed = re.compile(rf"Test Case '-\[{re.escape(suite)} {re.escape(test)}\]' passed \(([0-9.]+) seconds\)")
    expected, records = canonical_tier_options("unit", False), []
    for log_root in [Path(logs)] if logs else evidence_log_roots(Path(root)):
        for path in log_root.glob("*/gate.result.json"):
            try:
                result = read_json(path)
                if not path.is_symlink() and unit_result_status(result, expected) == "green":
                    records.append((path.stat().st_mtime, path, result))
            except (EvidenceError, OSError, ValueError, KeyError, TypeError):
                continue
    for _, path, result in sorted(records, key=lambda record: record[0], reverse=True):
        for attempt in result.get("attempts", []):
            for entry in attempt.get("files", []) if isinstance(attempt, dict) else []:
                try:
                    found = passed.search((path.parent / entry["path"]).read_text(errors="replace"))
                except (OSError, KeyError, TypeError):
                    continue
                if found:
                    return float(found.group(1))
    return None


def preferences_leaks(root, directory, command, *arguments):
    """Run scripts/testing/preferences-leaks.py around the tests of a Swift gate (Phase 2.9
    decision H1). A failure is an error of this run, so its gate.result.json can never authorize
    a commit after a leak or with a stale allowed list. A project without the script has no check."""
    script = Path(root) / "scripts/testing/preferences-leaks.py"
    if not script.is_file():
        return []
    report = Path(directory) / "preferences.txt"
    completed = subprocess.run([sys.executable, str(script), command, *arguments, "--report", str(report)],
                               check=False)
    if completed.returncode == 0:
        return []
    pointer = f", see {report.name}" if report.is_file() else ""
    return [f"preferences-leaks {command} exited {completed.returncode}{pointer}"]


def run_class_attempts(attempt, bound, selection, discovered, args, directory):
    """Run each class of a serial selection as its own authoritative attempt under its own timeout
    (DEFAULT_CLASS_TIMEOUT_SECONDS) within the run's budget, recording each class that ran out or
    never started in `bound`. Returns the errors that name them. The same lines go to stdout as
    they happen and to class-timeouts.txt, which the quiet gate prints after its fail line."""
    budget, started, notes, errors = bound["budgetSeconds"], time.monotonic(), [], []
    # NSUnbufferedIO=YES makes the runner's stdio unbuffered, so the start line of the case a hung
    # class is in reaches the log before the kill. A piped xctest log otherwise ends at a block.
    environment = {**os.environ, "NSUnbufferedIO": "YES"}
    for index, suite in enumerate(bound["classes"]):
        remaining = None if budget is None else budget - (time.monotonic() - started)
        if remaining is not None and remaining <= 0:
            bound["unrun"] = bound["classes"][index:]
            count = len(bound["unrun"])
            message = (f"the run's {budget} s budget ran out before {count} class{'' if count == 1 else 'es'} ran: "
                       + ", ".join(bound["unrun"]))
            notes.append("GATE CLASS UNRUN: " + message)
            errors.append(message)
            print(notes[-1], flush=True)
            break
        timeout = bound["classTimeoutSeconds"] if remaining is None else min(bound["classTimeoutSeconds"], remaining)
        chosen = {harness: [t for t in tests if serial_class(t) == suite] for harness, tests in selection.items()}
        include = class_filter(suite, args.filter, discovered, chosen, args.skip)
        result = attempt(f"class-{index:03d}", include, args.skip, False, "authoritative", chosen, timeout, environment)
        result.update({"class": suite, "timeoutSeconds": timeout})
        if result.get("intervention") == "timeout":
            result["unfinishedTests"] = unfinished_tests(
                (directory / result["files"][0]["path"]).read_text(errors="replace"))
            bound["timedOut"].append(suite)
            where = unfinished_where(result)
            if timeout >= bound["classTimeoutSeconds"]:
                limit = f"its {timeout:.0f} s bound"
            else:
                limit = f"the run's {budget} s budget, which left it {timeout:.0f} s"
            message = f"{suite} ran out of {limit} in {where} and was killed with its process tree"
            notes.append("GATE CLASS TIMEOUT: " + message)
            errors.append("class " + message)
            print(notes[-1], flush=True)
    if notes:
        (directory / "class-timeouts.txt").write_text("".join(note + "\n" for note in notes))
    return errors


TEST_STATE_LEDGER_VARIABLE = "LUNGFISH_TEST_LEAK_LEDGER"
TEST_STATE_LEDGER_NAME = "test-state-leaks.jsonl"
# Set to "off" in a parallel attempt, whose xctest workers share one defaults domain, so the observer's defaults check
# reads nothing there (TestStateObserver.domainCheckVariable, review LOOP-QA B1).
TEST_STATE_DOMAIN_VARIABLE = "LUNGFISH_TEST_STATE_DOMAIN"


def read_test_state_ledger(path):
    """The errors of one attempt's test-state ledger, one for each JSON line the observer wrote, each naming the test
    that left state behind and what it left, as in `test state leak: LungfishAppTests.X/testY left 1 active operation
    row "MAFFT" (Alignment, running)`. A line that is not a leak record is an error too, so a broken ledger never
    reads as clean. No ledger file means no leak."""
    if not path.is_file():
        return []
    errors = []
    for number, line in enumerate(path.read_text(errors="replace").splitlines(), 1):
        if not line.strip():
            continue
        try:
            record = json.loads(line)
        except ValueError:
            record = None
        if (not isinstance(record, dict) or not isinstance(record.get("test"), str) or not record["test"]
                or not isinstance(record.get("message"), str) or not record["message"]):
            errors.append(f"test state leak: line {number} of {path.name} is not a leak record")
            continue
        errors.append(f"test state leak: {record['test']} {record['message']}")
    return errors


def swift_testing_event_count(path):
    """The lines of a Swift Testing event stream that parse as JSON objects, 0 for a file that is absent or empty. A
    process killed mid-write leaves a partial last line, which does not hide the whole events before it."""
    try:
        lines = Path(path).read_text(errors="replace").splitlines()
    except OSError:
        return 0
    count = 0
    for line in lines:
        try:
            if isinstance(json.loads(line), dict):
                count += 1
        except ValueError:
            continue
    return count


RUNNER_HANG_RERUN_ROLE = "runner-hang-rerun"


def runner_hang_rerun_blocker(step, finished, hung, left, limit_seconds):
    """Why a Swift Testing step that hung with no event does not run again, or None when it does (FULLFIX, ruling 2 of the
    FULL2 review). Only the whole Swift Testing step runs again, only when every other attempt of the tier passed with no
    leak, only when no process of the hung tree outlived the kill, and only when the run's remaining budget (`left`,
    None for a run with no budget) holds the step's bound."""
    if step["bundle"] != SWIFT_TESTING_BUNDLE:
        return "only the whole Swift Testing step of a tier runs again"
    if any(attempt.get("passed") is not True for attempt in finished):
        return "another bundle of the tier did not pass"
    if hung.get("survivors"):
        return "a process of the hung tree is still alive after the kill"
    if left is not None and left < limit_seconds:
        return f"the run's budget leaves {max(left, 0):.0f} s, less than the step's {limit_seconds:.0f} s bound"
    return None


def run_bundle_attempts(attempt, bound, selection, directory):
    """Run each step of a full-tier plan (plan_full_tier) as its own authoritative attempt under its own bound
    (FULL_TIER_BUNDLE_TIMEOUT_SECONDS) within the run's budget, recording each bundle that ran out or never started in
    `bound`. A bundle's XCTest attempt runs its .xctest directly, and a Swift Testing attempt runs swift test with
    --disable-xctest. Returns the errors that name them. The same lines go to stdout as they happen and to
    bundle-timeouts.txt, which the quiet gate prints after its fail line. A Swift Testing step that is killed at its
    bound having written no event is named a runner hang (GATE RUNNER HANG), since no test started, and a discovery
    that lists no Swift Testing function plans no such step and says so (FULL2-SWIFT-TESTING-HANG)."""
    budget, started, notes, errors = bound["budgetSeconds"], time.monotonic(), [], []
    finished, hang_lines = [], []
    # Unbuffered stdio, as in run_class_attempts, so the start line of the case a hung bundle is in reaches the log.
    environment = {**os.environ, "NSUnbufferedIO": "YES"}
    for index, step in enumerate(bound["plan"]):
        remaining = None if budget is None else budget - (time.monotonic() - started)
        if remaining is not None and remaining <= 0:
            bound["unrun"] = [later["bundle"] for later in bound["plan"][index:]]
            count = len(bound["unrun"])
            message = (f"the run's {budget} s budget ran out before {count} bundle{'' if count == 1 else 's'} ran: "
                       + ", ".join(bound["unrun"]))
            notes.append("GATE BUNDLE UNRUN: " + message)
            errors.append(message)
            print(notes[-1], flush=True)
            break
        bundle, limit_seconds = step["bundle"], step["timeoutSeconds"]
        timeout = limit_seconds if remaining is None else min(limit_seconds, remaining)
        name = f"bundle-{index:02d}"
        if step["harness"] == "xctest":
            chosen = {"xctest": [t for t in selection["xctest"] if test_bundle(t) == bundle], "swift-testing": []}
            # A direct xctest run also runs the bundle's Swift Testing functions in the same process, which this
            # attempt does not score and the last harness runs again (review LOOP-M1, Q2), so switch them off here.
            result = attempt(name, "", "", False, "authoritative", chosen, timeout,
                             {**environment, "SWIFT_TESTING_ENABLED": "0"},
                             argv=["xcrun", "xctest", bound["binPath"] + "/" + bundle + ".xctest"])
        else:
            chosen = {"xctest": [], "swift-testing": selected(selection["swift-testing"], step["filter"], "")}
            result = attempt(name, step["filter"], "", False, "authoritative", chosen, timeout, environment,
                             extra=["--disable-xctest"])
        result.update({"bundle": bundle, "harness": step["harness"], "timeoutSeconds": timeout})
        if result.get("intervention") == "timeout":
            result["unfinishedTests"] = unfinished_tests(
                (directory / result["files"][0]["path"]).read_text(errors="replace"))
            bound["timedOut"].append(bundle)
            where = unfinished_where(result)
            if timeout >= limit_seconds:
                limit = f"its {timeout:.0f} s bound"
            else:
                limit = f"the run's {budget} s budget, which left it {timeout:.0f} s"
            blocker = None
            if step["harness"] == "swift-testing" and not swift_testing_event_count(directory / name / "swift-testing.jsonl"):
                # Not one event came, so no test started and the swift test runner itself hung. The full tier on
                # b475214ea read this as a case the log does not name, as if a test had failed.
                count = len(chosen["swift-testing"])
                plural = "" if count == 1 else "s"
                result["runnerHang"] = True
                blocker = runner_hang_rerun_blocker(
                    step, finished, result, None if budget is None else budget - (time.monotonic() - started),
                    limit_seconds)
                message = (f"{bundle} hung in the runner and wrote no Swift Testing event in {limit}, so none of its "
                           f"{count} discovered function{plural} started. The swift test runner never reached its first "
                           "test, so this is a runner fault and not a failed test. It was killed with its process tree.")
                if blocker is None:
                    message += " It runs once more, alone, as the last step of the tier."
                else:
                    message += (f" It does not run again, because {blocker}. The tier stays red, and a run with a hung "
                                "bundle cannot be the base of --rerun-of, so run the whole full tier again.")
                notes.append("GATE RUNNER HANG: " + message)
            else:
                message = f"{bundle} ran out of {limit} in {where} and was killed with its process tree"
                notes.append("GATE BUNDLE TIMEOUT: " + message)
            errors.append("bundle " + message)
            print(notes[-1], flush=True)
            if result.get("runnerHang") and blocker is None:
                # Once, alone, as the next step (FULLFIX, ruling 2 of the FULL2 review). The hung attempt stays in the
                # record as authoritative and red, and validate_runner_hang_rerun re-derives the clearance from it.
                again = attempt(name + "-rerun", step["filter"], "", False, RUNNER_HANG_RERUN_ROLE, chosen, limit_seconds,
                                environment, extra=["--disable-xctest"])
                again.update({"bundle": bundle, "harness": step["harness"], "timeoutSeconds": limit_seconds})
                if again.get("passed") is True and again.get("intervention") is None:
                    outcome = "cleared"
                    line = (f"GATE RUNNER HANG CLEARED: {bundle} hung in the runner with no Swift Testing event in {limit}, "
                            f"so no test of it ran, and its {count} function{plural} passed when it ran again alone. "
                            "File one backlog row for this hang.")
                    errors.remove("bundle " + message)
                    notes.remove("GATE RUNNER HANG: " + message)
                    bound["timedOut"].remove(bundle)
                elif again.get("intervention") == "timeout" and not swift_testing_event_count(
                        directory / (name + "-rerun") / "swift-testing.jsonl"):
                    outcome, again["runnerHang"] = "hung-again", True
                    line = (f"GATE RUNNER HANG AGAIN: {bundle} hung in the runner a second time with no Swift Testing "
                            "event, so the tier is red. Both attempts are kept. Read hang-snapshot.txt in each attempt "
                            "folder and check the load of the Mac before another full tier.")
                else:
                    outcome = "rerun-failed"
                    failed = sorted({t for h in again.get("harnesses", {}).values() for t in h.get("failedTests", [])
                                     if t != "<run>"})
                    if again.get("intervention") == "timeout":
                        again["unfinishedTests"] = unfinished_tests(
                            (directory / again["files"][0]["path"]).read_text(errors="replace"))
                        why = "it ran out of its bound in " + unfinished_where(again)
                    else:
                        why = ("these tests did not pass: " + ", ".join(failed[:5])) if failed else (
                            "it ended with " + "; ".join(again.get("errors", []) or ["no result"]))
                    line = (f"GATE RUNNER HANG RERUN FAILED: {bundle} hung in the runner with no Swift Testing event in "
                            f"{limit}, and when it ran again alone it did not pass ({why}), so the tier is red. Both "
                            "attempts are kept. Read the runner.log in each attempt folder and hang-snapshot.txt in the "
                            "first, and check the load of the Mac before another full tier.")
                bound["runnerHangs"] = [{"bundle": bundle, "functions": count, "outcome": outcome}]
                hang_lines.append(line)
                print(line, flush=True)
        finished.append(result)
    if not selection["swift-testing"]:
        # plan_full_tier adds no Swift Testing step when discovery lists no function. Discovery reads the function names
        # from discover-swift-testing.log, and the event file beside it stays empty for every swift test list, so an
        # empty event file says nothing of the discovery.
        line = "Swift Testing: no test discovered, not run"
        bound["swiftTesting"] = {"selected": 0, "executed": 0, "note": line}
        print(line, flush=True)
    if notes:
        (directory / "bundle-timeouts.txt").write_text("".join(note + "\n" for note in notes))
    if hang_lines:
        # Printed by the quiet gate whatever the verdict, beside load-flakes.txt.
        (directory / "runner-hangs.txt").write_text("".join(line + "\n" for line in hang_lines))
    return errors


def full_tier_bin_path(root, directory, options):
    """The command record of swift build --show-bin-path with the gate's options, and the folder it names, which
    holds each bundle's .xctest, or None when the command failed or named no canonical absolute path."""
    command = command_record(["swift", "build", "--skip-update", *options, "--show-bin-path"], root, directory,
                             "bin-path", split=True)
    lines = (directory / "bin-path.log").read_text(errors="replace").strip().splitlines()
    path = lines[-1].strip() if lines else ""
    if (command["exitStatus"] or command.get("intervention") is not None or not os.path.isabs(path)
            or os.path.normpath(path) != path):
        return command, None
    return command, path


def run_swift_gate(args):
    root, directory = Path(args.root).resolve(), Path(args.output).resolve()
    profile = getattr(args, "profile", None)
    if profile:
        sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
        from testing.catalog import load_catalog, profile_options, audit, audit_source_targets
        catalog = load_catalog(root)
        audit_source_targets(catalog, root)
        expected = profile_options(catalog, profile, args.require_tools)
        observed = {"tier": args.tier, "filter": args.filter, "skip": args.skip,
                    "parallel": args.parallel, "requireTools": args.require_tools,
                    "profile": profile, "workers": args.workers}
        if observed != expected:
            raise EvidenceError("profile selection differs from canonical catalog")
    # A run of named bundles (--bundles) binds itself to the whole full-tier run it answers (--rerun-of).
    rerun_of = getattr(args, "rerun_of", None)
    if ((getattr(args, "bundles", None) is not None or rerun_of)
            and (args.tier != "full" or not getattr(args, "full_tier_bundle", None))):
        raise EvidenceError("--bundles and --rerun-of work only with --tier full")
    if rerun_of and getattr(args, "bundles", None) is None:
        raise EvidenceError("--rerun-of needs --bundles, the bundles that answer the run it names")
    rerun_of = rerun_of_record(rerun_of) if rerun_of else None
    directory.mkdir(parents=True, exist_ok=False)
    source, started = source_identity(root), now()
    runtime = runtime_identity()
    version = command_record(["swift", "--version"], root, directory, "swift-version")
    runtime["swiftVersion"] = (directory / "swift-version.log").read_text().strip()
    runtime["swiftExecutable"] = shutil.which("swift")
    sdk = command_record(["xcrun", "--sdk", "macosx", "--show-sdk-path"], root, directory, "sdk-path", split=True)
    sdk_path = (directory / "sdk-path.log").read_text().strip()
    runtime["sdkPath"] = sdk_path
    discoveries, attempts, errors = [], [], []
    listed, flaky = sorted(set(getattr(args, "load_flake", None) or [])), None
    if any(LOAD_FLAKE_ID.fullmatch(test) is None for test in listed):
        errors.append("a load flake is not a test identifier of the form Target.Class/test")
    selection = {"xctest": [], "swift-testing": []}
    try:
        if sdk["exitStatus"] or sdk.get("intervention") is not None:
            raise EvidenceError("macOS SDK selection failed")
        options = build_options(sdk_path)
        if os.path.normpath(sdk_path) != sdk_path:
            raise EvidenceError("selected macOS SDK path is not canonical")
    except (OSError, TypeError, ValueError) as error:
        errors.append(str(error))
    if not errors:
        common = ["swift", "test", "--skip-update", *options]
        first = command_record([*common, "list", "--disable-swift-testing"], root, directory, "discover-xctest", split=True)
        discoveries.append(first)
        second = command_record([*common, "list", "--skip-build", "--disable-xctest", "--event-stream-output-path", str(directory / "discovered-swift-testing.jsonl"), "--event-stream-version", "0"], root, directory, "discover-swift-testing", split=True)
        discoveries.append(second)
        try:
            if any(d["exitStatus"] or d.get("intervention") is not None for d in [version, *discoveries]):
                raise EvidenceError("tool identity or test discovery failed")
            xctests = (directory / "discover-xctest.log").read_text().splitlines()
            if any(not re.fullmatch(r"[^\s/]+/[^\s]+", t) for t in xctests):
                raise EvidenceError("malformed XCTest discovery")
            discovered_tests = {"xctest": xctests, "swift-testing": sorted(discovered_swift_tests(
                directory / "discover-swift-testing.log",
                directory / "discovered-swift-testing.jsonl"))}
            stale = [test for test in listed if test not in set(xctests) | set(discovered_tests["swift-testing"])]
            if stale:
                raise EvidenceError("KNOWN_LOAD_FLAKES names no discovered test, so it is stale: " + ", ".join(stale))
            if profile:
                audit(catalog, xctests + discovered_tests["swift-testing"])
            selection = {harness: selected(tests, args.filter, args.skip)
                         for harness, tests in discovered_tests.items()}
            if not any(selection.values()):
                raise EvidenceError("empty test selection")
        except (EvidenceError, ValueError) as error:
            errors.append(str(error))
    discovered = directory / "discovered-swift-testing.jsonl"
    if discovered.exists():
        second["files"].append(file_record(discovered, directory))
    timeout_seconds = getattr(args, "timeout_seconds", None) or DEFAULT_TIER_TIMEOUT_SECONDS.get(args.tier)
    class_timeout = getattr(args, "class_timeout_seconds", None) or DEFAULT_CLASS_TIMEOUT_SECONDS.get(args.tier)
    class_bound = None
    if class_timeout is not None and not args.parallel:
        class_bound = {"classTimeoutSeconds": class_timeout, "budgetSeconds": timeout_seconds,
                       "classes": sorted({serial_class(t) for tests in selection.values() for t in tests}),
                       "timedOut": [], "unrun": []}
    # The full tier runs one attempt a bundle (plan_full_tier). A bare run with no --tier passes no bundle order, keeps
    # one attempt and is not full-tier evidence, because its options lack the order.
    order = list(getattr(args, "full_tier_bundle", None) or [])
    bundle_bound = bin_command = None
    if not errors and args.tier == "full" and order:
        class_bound = None
        try:
            bundle_bound = plan_full_tier(order, getattr(args, "bundles", None), selection)
            bundle_bound["budgetSeconds"] = timeout_seconds
            bin_command, bundle_bound["binPath"] = full_tier_bin_path(root, directory, options)
            if bundle_bound["binPath"] is None:
                raise EvidenceError("swift build --show-bin-path did not name the folder of the test bundles")
            absent = [step["bundle"] for step in bundle_bound["plan"] if step["harness"] == "xctest"
                      and not (Path(bundle_bound["binPath"]) / (step["bundle"] + ".xctest")).is_dir()]
            if absent:
                raise EvidenceError(f"{bundle_bound['binPath']} holds no .xctest for " + ", ".join(absent)
                                    + ", so build the tests first with swift build --build-tests")
        except EvidenceError as error:
            errors.append(str(error))
    preferences_before = directory / "preferences-before.json"
    if not errors:
        errors += preferences_leaks(root, directory, "snapshot", "--output", str(preferences_before))
    if not errors:
        def attempt(name, include, exclude, parallel, role, chosen, timeout=timeout_seconds, environment=None,
                    argv=None, extra=()):
            target = directory / name
            target.mkdir()
            # argv runs a command other than swift test, which a full-tier bundle attempt does (its .xctest alone).
            command = list(argv) if argv else [*common, "--skip-build", *extra, "--xunit-output", str(target / "xctest.xml"), "--event-stream-output-path", str(target / "swift-testing.jsonl"), "--event-stream-version", "0"]
            if include and not argv:
                command += ["--filter", include]
            if exclude and not argv:
                command += ["--skip", exclude]
            if parallel and not argv:
                command += ["--parallel", "--verbose"]
                if getattr(args, "workers", None):
                    command += ["--num-workers", str(args.workers)]
            # Each attempt names its own test-state ledger, where the observer of every bundle it loads writes a line
            # for each test that left state behind (TestStateObserver.swift, ruling QA-RELEASE-LOOP section 4).
            ledger = target / TEST_STATE_LEDGER_NAME
            env = {**(os.environ if environment is None else environment), TEST_STATE_LEDGER_VARIABLE: str(ledger)}
            if parallel:
                # Parallel xctest workers share one defaults domain.
                env[TEST_STATE_DOMAIN_VARIABLE] = "off"
            result = analyze_attempt(
                target,
                command_record(command, root, target, "runner", timeout_seconds=timeout, env=env),
                chosen, parallel, args.require_tools)
            if ledger.is_file():
                result["files"].append(file_record(ledger, target))
            leaks = read_test_state_ledger(ledger)
            if leaks:
                # The leak belongs to the attempt that ran the leaking test, so its bundle is red and a bundle
                # rerun can answer it (full_result_status).
                result["testStateLeaks"] = leaks
                result["errors"] = [*result.get("errors", []), *leaks]
                result["passed"] = False
            result["role"] = role
            for record in result["files"]:
                record["path"] = name + "/" + record["path"]
            attempts.append(result)
            return result

        def rerun_load_flakes(flaky):
            # Every failure is a listed load flake and nothing else went wrong. Each one runs once more alone, which is
            # the retry, so no class-wide diagnostic retry follows. A rerun is bound well under the tier's budget.
            rerun_bound = min(LOAD_FLAKE_RERUN_SECONDS, timeout_seconds or LOAD_FLAKE_RERUN_SECONDS)
            for index, test in enumerate(flaky):
                include = "^" + re.escape(test) + "$"
                chosen = {h: selected(tests, include, "") for h, tests in selection.items()}
                attempt(f"load-flake-{index}", include, "", False, "load-flake-rerun", chosen, rerun_bound)
    if not errors and class_bound is not None:
        try:
            errors += run_class_attempts(attempt, class_bound, selection, discovered_tests, args, directory)
        except EvidenceError as error:
            errors.append(str(error))
    elif not errors and bundle_bound is not None:
        errors += run_bundle_attempts(attempt, bundle_bound, selection, directory)
        # Each bundle ran alone, so no diagnostic retry follows. The listed load flakes of every bundle clear together.
        flaky = None if errors else load_flake_failures([a for a in attempts if a["role"] == "authoritative"], listed)
        if flaky:
            rerun_load_flakes(flaky)
    elif not errors:
        primary = attempt("primary", args.filter, args.skip, args.parallel, "authoritative", selection)
        # Assertion-only failures from complete runs, in XCTest or swift-testing, can be diagnosed in
        # isolation. Neither a clean diagnostic nor any retry changes primary. A retry cannot tell a
        # flake from a defect, because a class that fails only beside other tests passes alone, so a
        # green retry means only that the class does not fail alone.
        failed = [t for h in primary["harnesses"].values() for t in h["failedTests"] if t != "<run>"]
        classes = sorted({t.split("/")[0] for t in failed})
        flaky = load_flake_failures(primary, listed)
        if flaky:
            rerun_load_flakes(flaky)
        elif primary["exitStatus"] == 1 and all(h["completed"] for h in primary["harnesses"].values()) and 1 <= len(classes) <= 12:
            for index, suite in enumerate(classes):
                include = "^" + re.escape(suite) + "(/|$)"
                chosen = {h: selected(tests, include, "") for h, tests in selection.items()}
                attempt(f"retry-{index}", include, args.skip, False, "diagnostic-retry", chosen)
    # The xctest tool's domain is not checked here yet (DOMAIN-CHECK-GATE, decision MD63). Run the `domain-snapshot`
    # and `domain-check` commands of preferences-leaks.py by hand around a tier.
    if preferences_before.is_file():
        errors += preferences_leaks(root, directory, "check", "--before", str(preferences_before))
    if source_identity(root) != source:
        errors.append("source changed during gate")
    result = {"schemaVersion": 1, "kind": "swift", "source": source, "runtime": runtime,
              "argv": args.gate_argv[1:] if args.gate_argv[:1] == ["--"] else args.gate_argv, "startedAt": started, "endedAt": now(),
              "options": {"tier": args.tier, "filter": args.filter, "skip": args.skip, "parallel": args.parallel, "requireTools": args.require_tools,
                          "loadFlakes": listed},
              "identityCommand": version, "sdkCommand": sdk, "discovery": discoveries, "attempts": attempts,
              "errors": errors}
    if class_bound is not None:
        result["classBound"] = class_bound
    if order and args.tier == "full":
        result["options"].update(bundleOrder=order, bundles=getattr(args, "bundles", None), rerunOf=rerun_of)
    if bundle_bound is not None:
        result["bundleBound"], result["binPathCommand"] = bundle_bound, bin_command
    # Every authoritative attempt decides: the one primary attempt, each class of a split run or each bundle of the
    # full tier. Authoritative attempts whose only failures are listed load flakes are cleared when each one passed
    # alone on its rerun.
    authoritative = [a for a in attempts if a["role"] == "authoritative"]
    reruns = [a for a in attempts if a["role"] == "load-flake-rerun"]
    cleared = bool(flaky) and len(reruns) == len(flaky) and all(a["passed"] for a in reruns)
    if flaky:
        passed = [test for test, rerun in zip(flaky, reruns) if rerun["passed"]]
        result["loadFlakes"] = {"listed": listed, "failed": flaky, "passedAlone": passed,
                                "failedAlone": [test for test in flaky if test not in passed]}
        notes = [f"GATE LOAD FLAKE: {test} failed in the tier under load and passed alone on a rerun"
                 if test in passed else
                 f"GATE LOAD FLAKE FAILED AGAIN: {test} failed in the tier and failed again alone, so the tier is red"
                 for test in flaky]
        (directory / "load-flakes.txt").write_text("".join(note + "\n" for note in notes))
        for note in notes:
            print(note, flush=True)
    leak_lines = [leak for a in attempts for leak in a.get("testStateLeaks", [])]
    if leak_lines:
        (directory / "leaks.txt").write_text("".join(line + "\n" for line in leak_lines))
        print(f"GATE TEST STATE LEAKS: {len(leak_lines)}, listed in {directory / 'leaks.txt'}", flush=True)
    # A Swift Testing step that hung with no event and then passed alone is cleared by its rerun (run_bundle_attempts).
    hang_cleared = bundle_bound is not None and [h["outcome"] for h in bundle_bound.get("runnerHangs", [])] == ["cleared"]
    result["authorized"] = (bool(authoritative) and (
        all(a["passed"] or (hang_cleared and a.get("runnerHang") is True) for a in authoritative) or cleared)
                            and not errors)
    if profile:
        result["options"].update(profile=profile, workers=args.workers)
        result["catalogSha256"] = hashlib.sha256((root / "config/test-catalog.json").read_bytes()).hexdigest()
        result["reuseEligible"] = False
    write_json(directory / "gate.result.json", result)
    print("GATE " + ("PASS" if result["authorized"] else "FAIL") + " - evidence: " + str(directory / "gate.result.json"))
    return 0 if result["authorized"] else 1


def run_python_gate(args):
    directory, root = Path(args.output).resolve(), Path(args.root).resolve()
    directory.mkdir(parents=True, exist_ok=False)
    source, started, tick = source_identity(root), now(), time.monotonic()
    sys.path.insert(0, str(root))
    suite = unittest.defaultTestLoader.loadTestsFromNames(args.tests)
    count = suite.countTestCases()
    with (directory / "runner.log").open("x") as log, redirect_stdout(log), redirect_stderr(log):
        result = unittest.TextTestRunner(stream=log, verbosity=2).run(suite)
    errors = [] if source_identity(root) == source else ["source changed during gate"]
    payload = {"schemaVersion": 1, "kind": "python-unittest", "source": source,
               "runtime": runtime_identity(), "argv": [sys.executable, *sys.argv],
               "startedAt": started, "endedAt": now(), "wallTimeSeconds": time.monotonic() - tick,
               "options": {"modules": args.tests}, "exitStatus": 0 if result.wasSuccessful() else 1,
               "selected": count, "executed": result.testsRun - len(result.skipped), "skipped": len(result.skipped),
               "completed": count == result.testsRun, "errors": errors,
               "files": [file_record(directory / "runner.log", directory)],
               "authorized": count > 0 and count == result.testsRun and result.wasSuccessful() and not errors}
    write_json(directory / "gate.result.json", payload)
    print("Python gate " + ("PASS" if payload["authorized"] else "FAIL") + ": " + str(directory))
    return 0 if payload["authorized"] else 1


def read_json(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 16 * 1024 * 1024:
        raise EvidenceError("gate JSON is missing or unbounded")
    try:
        value = json.loads(path.read_bytes())
    except (ValueError, OSError) as error:
        raise EvidenceError("gate JSON is malformed") from error
    if not isinstance(value, dict):
        raise EvidenceError("gate JSON root must be an object")
    return value


def same_source(observed, expected):
    return expected.get("clean") is True and observed.get("clean") is True and observed.get("commit") == expected.get("commit")


def validate_class_split(bound, attempts):
    """A serial run split by class (DEFAULT_CLASS_TIMEOUT_SECONDS) authorizes only when every class
    of its selection ran once, in order, as an authoritative attempt that selected that class's
    tests alone, and no class ran out of its bound or was left unrun."""
    classes = bound.get("classes") if isinstance(bound, dict) else None
    if (not isinstance(classes, list) or not classes or len(set(map(str, classes))) != len(classes)
            or any(not isinstance(suite, str) for suite in classes)
            or bound.get("timedOut") or bound.get("unrun")
            or [attempt.get("class") for attempt in attempts] != classes
            or any(attempt.get("role") != "authoritative" for attempt in attempts)):
        raise EvidenceError("class-split gate did not run every class once")
    for attempt in attempts:
        for harness in attempt.get("harnesses", {}).values():
            if any(not isinstance(test, str) or serial_class(test) != attempt["class"]
                   for test in harness.get("selectedTests", [])):
                raise EvidenceError("class-split attempt selected another class's tests")


def validate_bundle_split(result, authoritative, swiftpm_options):
    """A full-tier run (plan_full_tier) authorizes only when it ran its plan: each bundle of its selection once, in the
    order of FULL_TIER_BUNDLES, as an authoritative attempt that ran that bundle's .xctest directly with no list of
    tests and selected that bundle's tests alone, then its Swift Testing attempts, with no bundle out of its bound or
    left unrun. The folder of the bundles must come from swift build --show-bin-path with the gate's options."""
    bound, options = result.get("bundleBound"), result.get("options", {})
    order = options.get("bundleOrder") if isinstance(options, dict) else None
    bundles = options.get("bundles") if isinstance(options, dict) else None
    plan = bound.get("plan") if isinstance(bound, dict) else None
    if (not isinstance(order, list) or not order or bound.get("order") != order or bound.get("timedOut")
            or bound.get("unrun") or not isinstance(plan, list) or not plan
            or any(not isinstance(step, dict) for step in plan)):
        raise EvidenceError("full-tier gate did not run every bundle once")
    run = order if bundles is None else bundles
    steps = [(step.get("bundle"), step.get("harness")) for step in plan]
    swift_steps = [bundle for bundle, harness in steps if harness == "swift-testing"]
    if (not isinstance(run, list) or bound.get("bundles") != [b for b in [*order, SWIFT_TESTING_BUNDLE] if b in run]
            or steps != [(attempt.get("bundle"), attempt.get("harness")) for attempt in authoritative]
            or [bundle for bundle, harness in steps if harness == "xctest"] != [b for b in order if b in run]
            or any(harness not in ("xctest", "swift-testing") for _, harness in steps)
            or steps[:len(steps) - len(swift_steps)] != [(b, "xctest") for b in order if b in run]
            or ((bundles is None or SWIFT_TESTING_BUNDLE in run) and swift_steps not in ([], [SWIFT_TESTING_BUNDLE]))):
        raise EvidenceError("full-tier gate did not run every bundle once")
    command = result.get("binPathCommand")
    bin_path = bound.get("binPath")
    if (not isinstance(command, dict)
            or command.get("argv") != ["swift", "build", "--skip-update", *swiftpm_options, "--show-bin-path"]
            or command.get("exitStatus") != 0 or command.get("intervention") is not None
            or not isinstance(bin_path, str) or not os.path.isabs(bin_path) or os.path.normpath(bin_path) != bin_path):
        raise EvidenceError("full-tier gate did not find its bundles through swift build --show-bin-path")
    for step, attempt in zip(plan, authoritative):
        harnesses = attempt.get("harnesses", {}) if isinstance(attempt.get("harnesses"), dict) else {}
        xctests = harnesses.get("xctest", {}).get("selectedTests", [])
        swift = harnesses.get("swift-testing", {}).get("selectedTests", [])
        bundle, argv = step["bundle"], attempt.get("argv") if isinstance(attempt.get("argv"), list) else []
        if step["harness"] == "xctest":
            good = (argv == ["xcrun", "xctest", bin_path + "/" + bundle + ".xctest"] and not swift
                    and all(isinstance(test, str) and test_bundle(test) == bundle for test in xctests))
        else:
            whole = bundle == SWIFT_TESTING_BUNDLE
            pattern = "" if whole else "^" + re.escape(bundle) + r"\."
            given = argv[argv.index("--filter") + 1:argv.index("--filter") + 2] if "--filter" in argv else []
            good = (isinstance(argv, list) and "--disable-xctest" in argv and step.get("filter") == pattern
                    and not xctests and argv.count("--filter") == (0 if whole else 1)
                    and given == ([] if whole else [pattern])
                    and (whole or all(isinstance(test, str) and test_bundle(test) == bundle for test in swift)))
        if not good:
            raise EvidenceError("full-tier attempt ran another bundle's tests or a list of tests")


def _command_shape(attempt):
    """An attempt's command without the paths of its own output files, so a rerun compares with the run it repeats."""
    argv = attempt.get("argv")
    if not isinstance(argv, list):
        return None
    return [argument for index, argument in enumerate(argv)
            if not (index and argv[index - 1] in ("--xunit-output", "--event-stream-output-path"))]


def validate_runner_hang_rerun(result, attempts):
    """Check a full-tier run that claims a runner hang clearance (FULLFIX, ruling 2 of the FULL2 review) and return the
    authoritative attempt its rerun clears. Nothing here trusts a flag of the record. The Swift Testing step is the last
    authoritative attempt, was killed at its bound, ran no test (executed 0, no event file with content) and left no
    process of its tree alive (survivors empty). Every other authoritative attempt passed with no error, and exactly one
    attempt follows, of role runner-hang-rerun, that ran the same command, selected the same tests, and passed with exit
    0 and no intervention. The record of the hang must equal what these attempts show. Any other shape cannot authorize
    a candidate."""
    bound = result.get("bundleBound")
    count = next((index for index, attempt in enumerate(attempts) if attempt.get("role") != "authoritative"),
                 len(attempts))
    authoritative, reruns = attempts[:count], attempts[count:]
    if (not isinstance(bound, dict) or len(authoritative) < 2 or len(reruns) != 1
            or reruns[0].get("role") != RUNNER_HANG_RERUN_ROLE):
        raise EvidenceError("retried gate cannot authorize candidate")
    *others, hung = authoritative
    rerun = reruns[0]
    chosen = hung.get("harnesses", {}).get("swift-testing", {}) if isinstance(hung.get("harnesses"), dict) else {}
    again = rerun.get("harnesses", {}).get("swift-testing", {}) if isinstance(rerun.get("harnesses"), dict) else {}
    tests = chosen.get("selectedTests")
    streams = [record for record in hung.get("files", []) if isinstance(record, dict)
               and str(record.get("path", "")).endswith("/swift-testing.jsonl")]
    if (hung.get("bundle") != SWIFT_TESTING_BUNDLE or hung.get("harness") != "swift-testing"
            or hung.get("intervention") != "timeout" or chosen.get("executed") != 0
            or any(record.get("sizeBytes") for record in streams)
            or hung.get("survivors")
            or not isinstance(tests, list) or not tests
            or any(other.get("passed") is not True or other.get("exitStatus") != 0 or other.get("errors")
                   or other.get("intervention") is not None or other.get("testStateLeaks") for other in others)
            or again.get("selectedTests") != tests or _command_shape(rerun) is None
            or _command_shape(rerun) != _command_shape(hung)
            or rerun.get("passed") is not True or rerun.get("exitStatus") != 0 or rerun.get("intervention") is not None):
        raise EvidenceError("runner hang rerun does not clear the hung step")
    if bound.get("runnerHangs") != [{"bundle": SWIFT_TESTING_BUNDLE, "functions": len(tests), "outcome": "cleared"}]:
        raise EvidenceError("runner hang record differs from the retained attempts")
    return [hung]


def validate_result(result, source):
    if result.get("schemaVersion") != 1 or result.get("authorized") is not True or not same_source(result.get("source", {}), source) or result.get("errors"):
        raise EvidenceError("gate result failed or source differs from candidate")
    if not result.get("argv") or not result.get("runtime") or not result.get("startedAt") or not result.get("endedAt"):
        raise EvidenceError("gate execution identity is incomplete")
    if result.get("kind") == "python-unittest":
        if result.get("exitStatus") != 0 or result.get("selected", 0) <= 0 or result.get("selected") != result.get("executed", 0) + result.get("skipped", 0) or result.get("completed") is not True:
            raise EvidenceError("Python gate did not complete its selection")
    elif result.get("kind") == "swift":
        sdk = result.get("sdkCommand", {})
        if (sdk.get("argv") != ["xcrun", "--sdk", "macosx", "--show-sdk-path"]
                or sdk.get("exitStatus") != 0 or sdk.get("intervention") is not None):
            raise EvidenceError("SDK selection command did not pass")
        sdk_path = result.get("runtime", {}).get("sdkPath")
        try:
            expected_options = build_options(sdk_path)
            if os.path.normpath(sdk_path) != sdk_path:
                raise ValueError("selected macOS SDK path is not canonical")
        except (OSError, TypeError, ValueError) as error:
            raise EvidenceError("SDK path identity is invalid") from error
        expected_prefix = ["swift", "test", "--skip-update", *expected_options]
        forbidden_overrides = {
            "--sdk", "--swift-sdk", "--experimental-swift-sdk", "--toolset",
            "--triple", "--arch", "--destination", "-Xlinker", "-Xcc",
        }
        forbidden_equals = (*forbidden_overrides, "--build-system", "-Xswiftc")
        attempts = result.get("attempts", [])
        # A run whose Swift Testing step hung with no event and passed on its rerun holds the one attempt that may keep
        # a watchdog intervention. validate_runner_hang_rerun names it and refuses any other shape of that rerun.
        hung = (validate_runner_hang_rerun(result, attempts) if "bundleBound" in result and any(
            isinstance(attempt, dict) and attempt.get("role") == RUNNER_HANG_RERUN_ROLE for attempt in attempts) else [])
        # A full-tier bundle attempt runs its .xctest directly, and validate_bundle_split checks its command.
        direct = [attempt for attempt in result.get("attempts", [])
                  if isinstance(attempt, dict) and isinstance(attempt.get("argv"), list) and attempt["argv"][:1] == ["xcrun"]]
        swiftpm_commands = result.get("discovery", []) + [
            attempt for attempt in result.get("attempts", []) if not any(attempt is other for other in direct)]
        for command in swiftpm_commands:
            argv = command.get("argv")
            tail = argv[len(expected_prefix):] if isinstance(argv, list) else []
            if (
                not isinstance(argv, list)
                or argv[:len(expected_prefix)] != expected_prefix
                or argv.count("--build-system") != 1
                or argv.count("-Xswiftc") != 4
                or argv.count(sdk_path) != 1
                or any(
                    not isinstance(argument, str)
                    or argument in forbidden_overrides
                    or any(argument.startswith(option + "=") for option in forbidden_equals)
                    for argument in tail
                )
            ):
                raise EvidenceError("SwiftPM gate did not use the selected SDK and swiftbuild options")
        commands = [result.get("identityCommand", {}), sdk, *swiftpm_commands, *direct]
        if "binPathCommand" in result:
            commands.append(result["binPathCommand"])
        if any(not isinstance(command, dict)
               or (command.get("intervention") is not None and not any(command is clear for clear in hung))
               for command in commands):
            raise EvidenceError("gate required watchdog intervention")
        attempts = result.get("attempts", [])
        cleared = []
        if "classBound" in result:
            validate_class_split(result["classBound"], attempts)
        elif "bundleBound" in result:
            authoritative = [attempt for attempt in attempts if attempt.get("role") == "authoritative"]
            validate_bundle_split(result, authoritative, expected_options)
            if len(authoritative) != len(attempts):
                cleared = hung or validate_load_flake_reruns(result, attempts)
        elif direct:
            raise EvidenceError("gate ran a test bundle directly outside a full-tier plan")
        elif len(attempts) != 1 or attempts[0].get("role") != "authoritative":
            # More than one attempt authorizes only when load flake reruns clear the primary attempt's failures.
            cleared = validate_load_flake_reruns(result, attempts)
        for attempt in attempts:
            if any(attempt is other for other in cleared):
                continue
            harnesses = attempt.get("harnesses", {})
            if attempt.get("exitStatus") != 0 or attempt.get("passed") is not True or attempt.get("errors") or not harnesses:
                raise EvidenceError("authoritative gate did not pass")
            if sum(h.get("selected", 0) for h in harnesses.values()) <= 0:
                raise EvidenceError("gate selection was empty")
            for h in harnesses.values():
                if h.get("completed") is not True or h.get("failures") != 0 or h.get("selected") != h.get("executed", 0) + h.get("skipped", 0) or h.get("missingTests") or h.get("unexpectedTests"):
                    raise EvidenceError("gate selection was incomplete")
                if result["options"].get("requireTools") and h.get("skipped"):
                    raise EvidenceError("required-tools gate skipped tests")
    else:
        raise EvidenceError("unknown gate kind")


# A passing unit-tier run also covers a descendant commit when every path
# changed since the gated commit is release-neutral (docs that no test reads,
# such as release notes). docs/contracts/VERIFICATION-ORDER.md owns the rule;
# config/release-contract.json gates.releaseNeutralPaths owns the list.
GATE_DIRECTORY_NAME = re.compile(r"^gate-[0-9]{8}-[0-9]{6}-([0-9a-f]{4,40})-[0-9]+$")


def is_release_neutral(path, patterns):
    for pattern in patterns:
        if pattern.endswith("/**"):
            if path.startswith(pattern[:-2]):
                return True
        elif path == pattern:
            return True
    return False


def _git(root, *args):
    return subprocess.run(["git", *args], cwd=root, capture_output=True, check=False)


def neutral_delta(root, ancestor, commit, patterns):
    """Return the paths changed from ancestor to commit when all are
    release-neutral, or None when commit does not descend from ancestor or
    any changed path is not neutral. Renames count as a delete plus an add,
    so moving a file out of a neutral folder is never hidden."""
    paths = changed_paths(root, ancestor, commit)
    return paths if paths is not None and all(is_release_neutral(path, patterns) for path in paths) else None


def changed_paths(root, ancestor, commit):
    """Every path changed from ancestor to commit, sorted, with renames split into a delete and an add, or None when
    commit does not descend from ancestor."""
    if _git(root, "merge-base", "--is-ancestor", ancestor, commit).returncode != 0:
        return None
    diff = _git(root, "diff", "--name-only", "-z", "--no-renames", ancestor, commit)
    if diff.returncode != 0:
        return None
    return sorted(os.fsdecode(raw) for raw in diff.stdout.split(b"\0") if raw)


def evidence_log_roots(root):
    """Gate-log folders of every worktree of this repository, this one first.
    Evidence is bound to a clean commit, not to the checkout that produced it,
    so a unit-tier run in a lane or program worktree covers the same commit in
    the primary checkout."""
    root = Path(root)
    roots = [root / ".build" / "gate-logs"]
    listing = _git(root, "worktree", "list", "--porcelain", "-z")
    if listing.returncode == 0:
        for field in listing.stdout.split(b"\0"):
            if field.startswith(b"worktree "):
                candidate = Path(os.fsdecode(field[len(b"worktree "):])) / ".build" / "gate-logs"
                if candidate not in roots:
                    roots.append(candidate)
    return roots


def unit_result_status(result, expected):
    """Classify one retained result: "green", "red", or None when it is not a
    canonical, clean unit-tier run or when its failure says nothing about the
    code (a watchdog intervention, or the checkout changing during the run).
    Inheritance and the red rule use this one predicate."""
    options = result.get("options", {})
    if result.get("kind") != "swift" or not isinstance(options, dict) or options.get("tier") != "unit":
        return None
    if any(options.get(key) != value for key, value in expected.items()):
        return None
    source = result.get("source", {})
    if (not isinstance(source, dict) or source.get("clean") is not True
            or not re.fullmatch(r"[0-9a-f]{40}", str(source.get("commit", "")))):
        return None
    if result.get("authorized") is True:
        try:
            validate_result(result, source)
        except EvidenceError:
            return None
        return "green"
    # A diagnostic retry never changes the verdict, so only the commands that
    # produced it can make a failure uninformative.
    authoritative = [attempt for attempt in result.get("attempts", [])
                     if isinstance(attempt, dict) and attempt.get("role") == "authoritative"]
    commands = [result.get("identityCommand"), result.get("sdkCommand"),
                *result.get("discovery", []), *authoritative]
    if any(isinstance(command, dict) and command.get("intervention") is not None for command in commands):
        return None
    # A checkout that changed under the run, or a Preferences check that could not read its
    # input (exit 4), says nothing about the code.
    if any("source changed" in str(error) or re.match(r"preferences-leaks [\w-]+ exited 4\b", str(error))
           for error in result.get("errors", [])):
        return None
    return "red"


def find_unit_evidence(root, commit, patterns, logs=None):
    """Return the unit-tier record for commit, or None when nothing covers it.

    Only canonical, clean unit-tier runs count (unit_result_status), and the
    newest such run on a commit decides that commit. kind "exact" means the
    newest run on commit passed. Without a run on commit, the nearest
    ancestor that has one and differs from commit only in release-neutral
    paths decides: kind "inherited" when its run passed, kind "red" when it
    failed. Without logs, every worktree's gate logs are searched."""
    root = Path(root)
    log_roots = [Path(logs)] if logs else evidence_log_roots(root)
    ancestry = _git(root, "rev-list", "--max-count=5000", commit)
    ancestors = ancestry.stdout.decode().split() if ancestry.returncode == 0 else [commit]
    expected = None
    runs = []
    for log_root in log_roots:
        try:
            directories = [entry for entry in log_root.iterdir() if entry.is_dir() and not entry.is_symlink()]
        except OSError:
            continue
        for directory in directories:
            named = GATE_DIRECTORY_NAME.match(directory.name)
            if named and not any(full.startswith(named.group(1)) for full in ancestors):
                continue
            path = directory / "gate.result.json"
            if path.is_symlink() or not path.is_file():
                continue
            try:
                result = read_json(path)
                if expected is None:
                    expected = canonical_tier_options("unit", False)
                status = unit_result_status(result, expected)
                if status is None:
                    continue
                digest = file_record(path, directory)["sha256"]
                runs.append((path.stat().st_mtime, status, result["source"]["commit"], path, digest))
            except (EvidenceError, OSError, ValueError, KeyError, TypeError):
                continue
    newest = {}
    # Newest first; at equal times a failure wins, so a tie never hides one.
    for modified, status, gated, path, digest in sorted(runs, key=lambda run: (run[0], run[1] == "red"), reverse=True):
        newest.setdefault(gated, (status, path, digest))

    def record(kind, gated, path, digest, changed):
        return {"schemaVersion": 1, "kind": kind, "candidateCommit": commit, "gatedCommit": gated,
                "resultPath": str(path), "resultSha256": digest, "changedPaths": changed,
                "releaseNeutralPaths": list(patterns)}

    if commit in newest:
        status, path, digest = newest[commit]
        return record("exact" if status == "green" else "red", commit, path, digest, [])
    # Otherwise the nearest ancestor with a verdict whose code the candidate
    # shares (every change since it is release-neutral) decides, green or red.
    # An ancestor whose code differs has nothing to say about the candidate.
    for ancestor in ancestors[1:]:
        if ancestor not in newest:
            continue
        changed = neutral_delta(root, ancestor, commit, patterns)
        if changed is None:
            continue
        status, path, digest = newest[ancestor]
        return record("inherited" if status == "green" else "red", ancestor, path, digest, changed)
    return None


def test_suite_names(text):
    """Conservative discovery for mixed files and extensions. Unrecognized unit suites require the whole tier."""
    return set(re.findall(r"\b(?:class|struct|extension|enum)\s+([A-Za-z_]\w*Tests)\b", text))


def _repair_scope(root, parent, commit, patterns):
    """One existing test target, regular Swift test files only. No shared helpers or renamed files."""
    diff = _git(root, "diff", "--raw", "-z", "--no-renames", parent, commit)
    if diff.returncode:
        return None
    entries = diff.stdout.split(b"\0")
    targets, suites = set(), set()
    for meta, raw in zip(entries[::2], entries[1::2]):
        path = os.fsdecode(raw)
        if is_release_neutral(path, patterns):
            continue
        match = re.fullmatch(r"Tests/([A-Za-z]\w*Tests)/(?:[\w.-]+/)*[\w+.-]+Tests(?:\+[\w.-]+)?\.swift", path)
        if (not match or "Replay" in path or not meta.startswith(b":100644 100644 ")
                or not meta.endswith(b" M")):
            return None
        targets.add(match[1])
        if match[1] != "LungfishXCUITests":
            old, new = (_git(root, "show", f"{rev}:{path}") for rev in (parent, commit))
            names = test_suite_names(new.stdout.decode())
            if (old.returncode or new.returncode or not names or names != test_suite_names(old.stdout.decode())
                    or any("Replay" in name for name in names)):
                return None
            suites.update(names)
    if len(targets) != 1:
        return None
    target = targets.pop()
    if target != "LungfishXCUITests" and package_test_folders(root).get(target) != f"Tests/{target}/":
        return None
    return target, suites


def _covers_unit_target(base, result, target, suites):
    """Require the same unit exclusions, no lost tests and no newly skipped cases."""
    expected = dict(canonical_tier_options("unit", False), tier="unit-target", filter="^" + target + r"\.")
    if (result["options"] != expected or len(result["attempts"]) != 1
            or any(arg.startswith("--timeout-seconds") for arg in result["argv"])):
        return False
    attempt = result["attempts"][0]
    argv = attempt["argv"]
    for option, key in (("--filter", "filter"), ("--skip", "skip")):
        if argv.count(option) != 1 or argv[argv.index(option) + 1] != expected[key]:
            return False
    if "--parallel" not in argv or len(base["attempts"]) != 1:
        return False
    before = base["attempts"][0]["harnesses"]
    after = attempt["harnesses"]
    if set(before) != set(after):
        return False
    executed = set()
    for harness, old in before.items():
        new = after[harness]
        previous = {name for name in old["selectedTests"] if name.startswith(target + ".")}
        selected = set(new["selectedTests"])
        skipped = set(new["skippedTests"])
        if (previous != selected or len(set(old["selectedTests"])) != old["selected"]
                or len(set(old["skippedTests"])) != old["skipped"]
                or not set(old["skippedTests"]) <= set(old["selectedTests"])
                or len(selected) != new["selected"] or len(skipped) != new["skipped"]
                or not skipped <= set(old["skippedTests"]) or not skipped <= selected
                or not selected - skipped <= set(new["completedTests"])):
            return False
        executed.update(name.split("/", 1)[0] for name in selected - skipped)
    return all(f"{target}.{suite}" in executed for suite in suites)


def preview_unit_evidence(root, commit, patterns, logs=None):
    """Opt-in, reviewed Preview exception. Never chain repairs or supersede a canonical verdict."""
    ordinary = find_unit_evidence(root, commit, patterns, logs)
    if ordinary is not None:
        return ordinary
    directory = Path(logs) if logs else Path(root) / ".build/gate-logs"
    review = directory / "preview-reviews" / (commit + ".md")
    if not review.is_file() or review.is_symlink() or review.parent.is_symlink():
        return None
    try:
        parents = _git(root, "rev-list", "--parents", "-1", commit).stdout.decode().split()
        if len(parents) != 2 or parents[0] != commit:
            return None
        parent = parents[1]
        scope = _repair_scope(root, parent, commit, patterns)
        if not scope:
            return None
        target, suites = scope
        content = review.read_bytes()
        lines = content.decode().splitlines()
        if (len(lines) < 3 or lines[0] != f"PREVIEW-REPAIR: PASS {parent} {commit} {target}"
                or not any(line.strip() for line in lines[2:]) or any("PREVIEW-REPAIR:" in line for line in lines[1:])):
            return None
        base = find_unit_evidence(root, parent, patterns, logs)
        if not base or base["kind"] not in ("exact", "inherited"):
            return None
        expected_hashes = [base["resultSha256"]]
        supplements = [{"path": str(review), "sha256": hashlib.sha256(content).hexdigest(), "type": "review"}]
        if target != "LungfishXCUITests":
            # Use the newest matching run, never a handpicked success from before a failure.
            candidates = []
            for folder in ([directory] if logs else evidence_log_roots(root)):
                for path in folder.glob("*/gate.result.json"):
                    if path.is_symlink() or path.parent.is_symlink():
                        continue
                    try:
                        raw = path.read_bytes()
                        result = json.loads(raw)
                        if (result["source"]["commit"] != commit or result["options"]["tier"] != "unit-target"
                                or result["options"]["filter"] != "^" + target + r"\."):
                            continue
                    except (OSError, ValueError, KeyError, TypeError):
                        continue
                    candidates.append((path.stat().st_mtime_ns, path, hashlib.sha256(raw).hexdigest(), result))
            if not candidates:
                return None
            candidates.sort(key=lambda row: row[0], reverse=True)
            stamp, path, digest, result = candidates[0]
            if len(candidates) > 1 and candidates[1][0] == stamp:
                return None
            if result["source"]["clean"] is not True or result.get("kind") != "swift":
                return None
            if result.get("authorized") is not True:
                return dict(base, kind="red", candidateCommit=commit, gatedCommit=commit,
                            resultPath=str(path), resultSha256=digest)
            validate_result(result, result["source"])
            if not _covers_unit_target(read_json(Path(base["resultPath"])), result, target, suites):
                return None
            expected_hashes.append(digest)
            supplements.append({"path": str(path), "sha256": digest, "type": "target"})
        if lines[1] != "Evidence " + " ".join(expected_hashes):
            return None
        return dict(base, kind="reviewed-repair", candidateCommit=commit, target=target,
                    changedPaths=changed_paths(root, base["gatedCommit"], commit), supplements=supplements)
    except (OSError, KeyError, IndexError, TypeError, ValueError, AttributeError):
        return None


def full_result_status(result, expected):
    """Classify one retained full-tier result (Phase 3.1 ruling QA-RELEASE-LOOP, question 3) as ("green", []),
    ("red", the bundles whose attempt failed) or ("red", None) when the run failed outside its bundles, as a leak
    of Preferences does. None when it is not a canonical, clean full-tier run of one attempt a bundle (its options
    equal the canonical selection apart from bundles and rerunOf), or when its failure says nothing about the code:
    a watchdog, a bundle out of its bound, a spent budget, a changed checkout or a check that could not read its input."""
    options = result.get("options", {})
    if (result.get("kind") != "swift" or not isinstance(options, dict) or options.get("tier") != "full"
            or not isinstance(result.get("bundleBound"), dict)):
        return None
    if any(options.get(key) != value for key, value in expected.items() if key not in ("bundles", "rerunOf")):
        return None
    source = result.get("source", {})
    if (not isinstance(source, dict) or source.get("clean") is not True
            or not re.fullmatch(r"[0-9a-f]{40}", str(source.get("commit", "")))):
        return None
    if result.get("authorized") is True:
        try:
            validate_result(result, source)
        except EvidenceError:
            return None
        return "green", []
    attempts = [attempt for attempt in result.get("attempts", []) if isinstance(attempt, dict)]
    authoritative = [attempt for attempt in attempts if attempt.get("role") == "authoritative"]
    bound = result["bundleBound"]
    commands = [result.get("identityCommand"), result.get("sdkCommand"), result.get("binPathCommand"),
                *result.get("discovery", []), *authoritative]
    if (any(isinstance(command, dict) and command.get("intervention") is not None for command in commands)
            or bound.get("timedOut") or bound.get("unrun") or not isinstance(bound.get("plan"), list)
            or len(authoritative) != len(bound["plan"]) or not authoritative):
        return None
    if any("source changed" in str(error) or re.match(r"preferences-leaks [\w-]+ exited 4\b", str(error))
           for error in result.get("errors", [])):
        return None
    red = sorted({str(attempt.get("bundle")) for attempt in authoritative if attempt.get("passed") is not True})
    return "red", (red if red and not result.get("errors") else None)


def rerun_base_refusal(result, expected):
    """Why no run of named bundles can answer the whole full-tier run `result`, or None when one can (efficiency-monitor
    action 135 of the issue 37 history). find_full_evidence reads the reruns of a base only when full_result_status
    gives it a status and, for a red, the bundles that failed, so a rerun of any other base passes and covers nothing.
    The decision is full_result_status alone, and the checks below only pick the words."""
    status = full_result_status(result, expected)
    if status is not None and status[1] is not None:
        return None
    bound = result.get("bundleBound") if isinstance(result.get("bundleBound"), dict) else {}
    source = result.get("source") if isinstance(result.get("source"), dict) else {}
    options = result.get("options") if isinstance(result.get("options"), dict) else {}
    errors = [str(error) for error in result.get("errors", [])] if isinstance(result.get("errors"), list) else []
    # The commands full_result_status reads, so a watchdog on a diagnostic retry, which changes no verdict, is no cause.
    commands = [result.get("identityCommand"), result.get("sdkCommand"), result.get("binPathCommand"),
                *result.get("discovery", []), *[attempt for attempt in result.get("attempts", [])
                                                if isinstance(attempt, dict) and attempt.get("role") == "authoritative"]]
    timed_out, unrun = bound.get("timedOut") or [], bound.get("unrun") or []
    if timed_out:
        reason = f"{', '.join(map(str, timed_out))} ran out of {'its' if len(timed_out) == 1 else 'their'} bound"
    elif unrun:
        reason = f"the run's budget ran out before {', '.join(map(str, unrun))} ran"
    elif any(isinstance(command, dict) and command.get("intervention") is not None for command in commands):
        reason = "a command of the run needed the watchdog"
    elif any("source changed" in error for error in errors):
        reason = "the checkout changed during the run"
    elif source.get("clean") is not True:
        reason = "it ran on a checkout with uncommitted changes"
    elif any(options.get(key) != value for key, value in expected.items() if key not in ("bundles", "rerunOf")):
        reason = "its selection differs from the full tier of this checkout"
    elif any(re.match(r"preferences-leaks [\w-]+ exited 4\b", error) for error in errors):
        reason = "its Preferences check could not read its input"
    elif status is not None:
        reason = "it failed outside its bundles" + (f" ({errors[0]})" if errors else "")
    else:
        reason = "it is no canonical full-tier run with one attempt for each bundle of its plan"
    return f"--rerun-of names a run that no rerun can answer, because {reason}, so run the whole full tier again."


def package_test_folders(root):
    """The test folder of each SwiftPM test target, `Tests/<bundle>/` unless Package.swift names another path."""
    from release_contract import swiftpm_targets
    text = (Path(root) / "Package.swift").read_text(encoding="utf-8")
    return {name: path.rstrip("/") + "/" for kind, name, path in swiftpm_targets(text) if kind == "testTarget"}


def full_evidence_results(record):
    """The (resultPath, resultSha256) of every result a full-tier record cites, its base first."""
    if record.get("kind") == "composite":
        return [(record["base"]["resultPath"], record["base"]["resultSha256"]),
                *[(rerun["resultPath"], rerun["resultSha256"]) for rerun in record["reruns"]]]
    return [(record["resultPath"], record["resultSha256"])]


def find_full_evidence(root, commit, patterns, test_folders, logs=None):
    """Return the full-tier record for commit, or None when nothing covers it (docs/contracts/VERIFICATION-ORDER.md,
    rows "Stable keeps the full tier" and "Rerun one bundle").

    Only canonical, clean full-tier runs count (full_result_status), and the newest whole run on a commit decides
    that commit. kind "exact" means the newest whole run on commit passed, and kind "inherited" that it passed on
    the nearest ancestor and every change since is release-neutral. Otherwise the nearest ancestor whose whole run
    differs from commit only in release-neutral paths and the test folders of SwiftPM test targets decides. Every
    bundle red in that run, and every bundle whose folder changed since, needs its newest rerun bound to that run
    (--rerun-of) green, on a commit between the two whose folder for that bundle equals the candidate's, and then
    the record is kind "composite". A red rerun of code the candidate shares, or a red run with release-neutral
    changes since, gives kind "red". Without logs, every worktree's gate logs are searched."""
    root = Path(root)
    log_roots = [Path(logs)] if logs else evidence_log_roots(root)
    ancestry = _git(root, "rev-list", "--max-count=5000", commit)
    ancestors = ancestry.stdout.decode().split() if ancestry.returncode == 0 else [commit]
    known, expected, wholes, reruns = set(ancestors), None, [], []
    for log_root in log_roots:
        try:
            directories = [entry for entry in log_root.iterdir() if entry.is_dir() and not entry.is_symlink()]
        except OSError:
            continue
        for directory in directories:
            named = GATE_DIRECTORY_NAME.match(directory.name)
            if named and not any(full.startswith(named.group(1)) for full in ancestors):
                continue
            path = directory / "gate.result.json"
            if path.is_symlink() or not path.is_file():
                continue
            try:
                result = read_json(path)
                if expected is None:
                    expected = canonical_tier_options("full", False)
                status = full_result_status(result, expected)
                if status is None or result["source"]["commit"] not in known:
                    continue
                options = result["options"]
                run = {"modified": path.stat().st_mtime, "status": status[0], "red": status[1],
                       "commit": result["source"]["commit"], "path": str(path),
                       "digest": file_record(path, directory)["sha256"], "options": options}
                (wholes if options.get("bundles") is None else reruns).append(run)
            except (EvidenceError, OSError, ValueError, KeyError, TypeError):
                continue
    newest = {}
    # Newest first, and at equal times a failure wins, so a tie never hides one.
    for run in sorted(wholes, key=lambda run: (run["modified"], run["status"] == "red"), reverse=True):
        newest.setdefault(run["commit"], run)

    def under(path, folders):
        return any(path.startswith(folder) for folder in folders)

    every_folder = list(test_folders.values())

    def eligible(paths):
        return all(is_release_neutral(path, patterns) or under(path, every_folder) for path in paths)

    def same(options, other):
        def strip(value):
            return {key: item for key, item in value.items() if key not in ("bundles", "rerunOf")}
        return strip(options) == strip(other)

    def record(kind, run, changed):
        return {"schemaVersion": 1, "kind": kind, "candidateCommit": commit, "gatedCommit": run["commit"],
                "resultPath": run["path"], "resultSha256": run["digest"], "changedPaths": changed,
                "releaseNeutralPaths": list(patterns)}

    for gated in ancestors:
        base = newest.get(gated)
        delta = None if base is None else changed_paths(root, gated, commit)
        if delta is None:
            continue
        neutral = all(is_release_neutral(path, patterns) for path in delta)
        if base["status"] == "green" and neutral:
            return record("exact" if gated == commit else "inherited", base, delta)
        if not eligible(delta):
            continue
        # This run decides: the candidate shares its code, and only test folders and release-neutral paths differ.
        if base["red"] is None and base["status"] == "red":
            return record("red", base, delta) if neutral else None
        needed = sorted(set(base["red"]) | {bundle for bundle, folder in test_folders.items() if under_paths(delta, folder)})
        covered, red_rerun = [], None
        for bundle in needed:
            folders = every_folder if bundle == SWIFT_TESTING_BUNDLE else [test_folders.get(bundle, "\0")]
            bound = [run for run in reruns if bundle in (run["options"].get("bundles") or [])
                     and isinstance(run["options"].get("rerunOf"), dict)
                     and run["options"]["rerunOf"].get("commit") == gated
                     and run["options"]["rerunOf"].get("resultSha256") == base["digest"]
                     and same(run["options"], base["options"]) and changed_paths(root, gated, run["commit"]) is not None]
            latest = max(bound, key=lambda run: (run["modified"], run["status"] == "red"), default=None)
            since = None if latest is None else changed_paths(root, latest["commit"], commit)
            fresh = since is not None and eligible(since) and not any(under(path, folders) for path in since)
            if latest is None or not fresh:
                break
            if latest["status"] == "red":
                red_rerun = latest
                break
            covered.append({"bundle": bundle, "commit": latest["commit"], "resultPath": latest["path"],
                            "resultSha256": latest["digest"]})
        if len(covered) == len(needed):
            return {"schemaVersion": 1, "kind": "composite", "candidateCommit": commit,
                    "base": {"commit": gated, "resultPath": base["path"], "resultSha256": base["digest"],
                             "redBundles": list(base["red"])},
                    "reruns": covered, "changedPaths": delta, "releaseNeutralPaths": list(patterns)}
        if red_rerun is not None:
            return record("red", red_rerun, changed_paths(root, red_rerun["commit"], commit))
        return record("red", base, delta) if base["status"] == "red" and neutral else None
    return None


def under_paths(paths, folder):
    return any(path.startswith(folder) for path in paths)


# How long a waiter gives other gate runs, and how long a run folder may go
# unwritten before it counts as a crashed run: one whole unit tier.
GATE_RUN_BUDGET_SECONDS = 60 * 60


def process_command_lines():
    listing = subprocess.run(["/bin/ps", "-axo", "command="], capture_output=True, text=True, check=False)
    return listing.stdout if listing.returncode == 0 else ""


def _result_written(path):
    """True once a run's gate.result.json holds its whole record. write_json
    creates the file before it writes, and every record ends in a newline."""
    try:
        with open(path, "rb") as handle:
            handle.seek(-1, os.SEEK_END)
            return handle.read(1) == b"\n"
    except OSError:
        return False


def worktree_heads(root):
    """Each worktree's HEAD, keyed by its resolved path. Read from git
    worktree list, because inside a hook run from a linked worktree git exports
    GIT_DIR, and `git rev-parse HEAD` in any other worktree then answers for
    the worktree that is pushing."""
    heads = {}
    listing = _git(Path(root), "worktree", "list", "--porcelain", "-z")
    if listing.returncode != 0:
        return heads
    path = None
    for field in listing.stdout.split(b"\0"):
        if field.startswith(b"worktree "):
            path = Path(os.fsdecode(field[len(b"worktree "):])).resolve()
        elif field.startswith(b"HEAD ") and path is not None:
            heads[path] = field[len(b"HEAD "):].decode()
    return heads


def live_gate_runs(root, max_age=GATE_RUN_BUDGET_SECONDS, process_lines=process_command_lines):
    """(folder, short commit) for each full-suite-gate.sh run still writing
    evidence in any worktree of this repository. The folder is named for the
    short commit and the pid of full-suite-gate.sh."""
    entries = []
    for parent in evidence_log_roots(root):
        try:
            entries += list(parent.iterdir())
        except OSError:
            continue
    live = []
    listing = None
    for entry in entries:
        match = GATE_DIRECTORY_NAME.match(entry.name)
        if match is None or _result_written(entry / "gate.result.json"):
            continue
        # A run writes its logs continuously. A folder untouched for longer
        # than the unit tier's whole budget belongs to a crashed run, even
        # if its pid now names an unrelated process.
        touched = 0.0
        for item in [entry, *entry.rglob("*")]:
            try:
                touched = max(touched, item.lstat().st_mtime)
            except OSError:
                continue
        if time.time() - touched > max_age:
            continue
        try:
            os.kill(int(entry.name.rsplit("-", 1)[1]), 0)
            live.append((entry, match.group(1)))
            continue
        except PermissionError:
            live.append((entry, match.group(1)))
            continue
        except (ProcessLookupError, ValueError):
            pass
        # full-suite-gate.sh --bg exits after it starts the gate, so its pid
        # is gone while the run goes on under a command line naming the folder.
        if listing is None:
            listing = process_lines()
        if str(entry) in listing:
            live.append((entry, match.group(1)))
    return live


def related_live_gates(root, commit, patterns, max_age=GATE_RUN_BUDGET_SECONDS,
                       process_lines=process_command_lines):
    """Live gate runs named for commit or for an ancestor whose changes since
    are all release-neutral."""
    return [(folder, short) for folder, short in live_gate_runs(root, max_age, process_lines)
            if commit.startswith(short) or (
                patterns and neutral_delta(root, short, commit, patterns) is not None)]


def deciding_unit_gate(root, commit, patterns, max_age=GATE_RUN_BUDGET_SECONDS,
                       process_lines=process_command_lines):
    """The short commit of a unit-tier run, in any worktree, whose result will
    decide commit: a run on commit itself, or on an ancestor whose changes
    since are all release-neutral (find_unit_evidence then inherits it, green
    or red). Only a unit-tier run on a checkout still at its commit counts.
    Other tiers are never unit evidence, and a run whose checkout moved
    records "source changed during gate", which decides nothing."""
    listing = heads = None
    for folder, short in related_live_gates(root, commit, patterns, max_age, process_lines):
        if listing is None:
            listing, heads = process_lines(), worktree_heads(root)
        unit_tier = any(
            re.search(rf"--output (?:.*/)?{re.escape(folder.name)}(\s|$)", line)
            and re.search(r"--tier unit(\s|$)", line)
            for line in listing.splitlines()
        )
        if unit_tier and heads.get(folder.parent.parent.parent.resolve(), "").startswith(short):
            return short
    return None


def local_gate_run(root, max_age=GATE_RUN_BUDGET_SECONDS, process_lines=process_command_lines):
    """The short commit of a full-suite-gate.sh run in this checkout. SwiftPM
    builds one thing at a time per .build folder, so a second run here would
    only wait on its lock, invisibly and against its own clock."""
    local = Path(root) / ".build" / "gate-logs"
    for folder, short in live_gate_runs(root, max_age, process_lines):
        if folder.parent == local:
            return short
    return None


def release_neutral_patterns(root):
    from release_contract import load_contract
    return load_contract(Path(root) / "config/release-contract.json").gates.releaseNeutralPaths


def run_unit_evidence(args):
    root = Path(args.root).resolve()
    patterns = release_neutral_patterns(root)
    commits = []
    for commit in args.commit:
        resolved = _git(root, "rev-parse", "--verify", "--quiet", commit + "^{commit}")
        commits.append((commit, resolved.stdout.decode().strip() if resolved.returncode == 0 else ""))

    def records():
        return [preview_unit_evidence(root, full, patterns, args.logs) if full else None for _, full in commits]

    found = records()
    if args.wait and not any(record and record["kind"] == "red" for record in found):
        # One budget covers both waits. Exit 4 when it runs out: the caller
        # must not start a unit tier that would queue behind a running one.
        deadline = time.monotonic() + args.wait_seconds
        uncovered = [full for (_, full), record in zip(commits, found) if full and record is None]
        steps = (
            (lambda: next((short for full in uncovered
                           if (short := deciding_unit_gate(root, full, patterns)) is not None), None),
             "a unit-tier run on {} decides a pushed commit and is in progress; waiting for its evidence"),
            (lambda: local_gate_run(root),
             "a gate run on {} is using this checkout's build folder; waiting for it to finish"),
        )
        for running, announce in steps:
            if all(record is not None for record in found):
                break
            short = running()
            if short is None:
                continue
            print(f"unit-evidence: {announce.format(short)}.", file=sys.stderr, flush=True)
            while running() is not None:
                if time.monotonic() > deadline:
                    print(f"unit-evidence: the gate run on {short} has not finished after "
                          f"{args.wait_seconds:g} seconds; check its gate-logs folder.", file=sys.stderr)
                    return 4
                time.sleep(args.poll_seconds)
            found = records()
            if any(record and record["kind"] == "red" for record in found):
                break
        # Asked again last, so a run that finished since the first look is
        # reused rather than repeated.
        found = records()
    covered = True
    red = False
    for (commit, full), record in zip(commits, found):
        if record is None:
            covered = False
            print(f"none {commit}")
        elif record["kind"] == "red":
            covered = False
            red = True
            print(f"red {full} failed on {record['gatedCommit']} {record['resultPath']}")
        elif record["kind"] == "exact":
            print(f"exact {full} {record['resultPath']}")
        elif record["kind"] == "reviewed-repair":
            print(f"reviewed-repair {full} {record['target']} from {record['gatedCommit']}")
        else:
            print(f"inherited {full} from {record['gatedCommit']} "
                  f"({len(record['changedPaths'])} release-neutral paths) {record['resultPath']}")
    # 0 covered, 1 not covered, 3 the code already failed the unit tier,
    # 4 (with --wait) a run it waited for outlasted the budget.
    return 0 if covered else (3 if red else 1)


def run_full_evidence(args):
    """Print one line for each commit and exit as unit-evidence does: 0 when a green full-tier record covers every
    commit, 1 when one is not covered, 3 when one already failed the full tier."""
    root = Path(args.root).resolve()
    patterns = release_neutral_patterns(root)
    folders = package_test_folders(root)
    covered, red = True, False
    for commit in args.commit:
        resolved = _git(root, "rev-parse", "--verify", "--quiet", commit + "^{commit}")
        full = resolved.stdout.decode().strip() if resolved.returncode == 0 else ""
        record = find_full_evidence(root, full, patterns, folders, args.logs) if full else None
        if record is None:
            covered = False
            print(f"none {commit}")
        elif record["kind"] == "red":
            covered, red = False, True
            print(f"red {full} failed on {record['gatedCommit']} {record['resultPath']}")
        elif record["kind"] == "composite":
            bundles = ", ".join(rerun["bundle"] for rerun in record["reruns"])
            print(f"composite {full} from {record['base']['commit']} with green reruns of {bundles} "
                  f"({len(record['changedPaths'])} changed paths) {record['base']['resultPath']}")
        elif record["kind"] == "exact":
            print(f"exact {full} {record['resultPath']}")
        else:
            print(f"inherited {full} from {record['gatedCommit']} "
                  f"({len(record['changedPaths'])} release-neutral paths) {record['resultPath']}")
    return 0 if covered else (3 if red else 1)


def rerun_of_record(path):
    """The rerunOf record of a run of named bundles, which binds it to the whole full-tier run it answers. A base that
    no rerun can answer (rerun_base_refusal) is refused here, before anything runs."""
    path = Path(path).resolve()
    result = read_json(path)
    options = result.get("options", {})
    commit = str(result.get("source", {}).get("commit", "")) if isinstance(result.get("source"), dict) else ""
    if (result.get("kind") != "swift" or not isinstance(options, dict) or options.get("tier") != "full"
            or options.get("bundles") is not None or "bundleBound" not in result
            or not re.fullmatch(r"[0-9a-f]{40}", commit)):
        raise EvidenceError("--rerun-of must name the gate.result.json of a whole full-tier run on a clean commit")
    try:
        refusal = rerun_base_refusal(result, canonical_tier_options("full", False))
    except (AttributeError, KeyError, TypeError) as error:
        raise EvidenceError("--rerun-of must name the gate.result.json of a whole full-tier run on a clean commit") from error
    if refusal:
        raise EvidenceError(refusal)
    return {"commit": commit, "resultPath": str(path), "resultSha256": hashlib.sha256(path.read_bytes()).hexdigest()}


def run_rerun_base(args):
    """The rerun-base command, which full-suite-gate.sh runs on its --rerun-of file before a test runs, so the
    refusal reaches the shell under --quiet too. Exit 0 when a rerun can answer the run, 64 with the words when not."""
    try:
        rerun_of_record(args.result)
    except EvidenceError as error:
        print(str(error), file=sys.stderr)
        return 64
    return 0


def result_files(result):
    records = list(result.get("files", []))
    records += result.get("identityCommand", {}).get("files", [])
    records += result.get("sdkCommand", {}).get("files", [])
    records += result.get("binPathCommand", {}).get("files", [])
    for command in result.get("discovery", []) + result.get("attempts", []):
        records += command.get("files", [])
    return records


def verify_sdk_stdout(result, result_path):
    if result.get("kind") != "swift":
        return
    records = result.get("sdkCommand", {}).get("files")
    stdout = [record for record in records if isinstance(record, dict) and record.get("path") == "sdk-path.log"] if isinstance(records, list) else []
    if len(stdout) != 1:
        raise EvidenceError("SDK command stdout record is missing or duplicated")
    directory = result_path.parent
    path = directory / "sdk-path.log"
    try:
        if file_record(path, directory) != stdout[0]:
            raise EvidenceError("SDK command stdout record differs from retained bytes")
        output = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as error:
        raise EvidenceError("SDK command stdout is unreadable") from error
    if output != result.get("runtime", {}).get("sdkPath", "") + "\n":
        raise EvidenceError("SDK command stdout differs from runtime SDK path")


def canonical_profile_options(profile, require_tools=False):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
    from testing.catalog import load_catalog, profile_options
    return profile_options(load_catalog(Path(__file__).resolve().parents[2]), profile, require_tools)


def canonical_tier_options(tier, require_tools):
    if tier in ("quick", "headless", "release", "extended", "ui", "tool-conformance"):
        return canonical_profile_options(tier, require_tools)
    script = Path(__file__).resolve().parents[1] / "full-suite-gate.sh"
    argv = ["/bin/bash", str(script), "--tier", tier, "--describe-selection"]
    if require_tools:
        argv.append("--require-tools")
    process = subprocess.run(argv, capture_output=True, text=True, check=False,
                             env={**os.environ, "LUNGFISH_RELEASE_PYTHON": sys.executable})
    if process.returncode != 0:
        raise EvidenceError("canonical gate selection could not be resolved")
    return json.loads(process.stdout)


MANAGED_LOCK_RELATIVE = Path("Sources/LungfishWorkflow/Resources/ManagedTools/third-party-tools-lock.json")


def validate_python_runtime_pin(tool, source_root, manifest_path):
    runtime = tool.get("pythonRuntime")
    if not isinstance(runtime, dict) or tool.get("sourceOverlay") is not None:
        raise EvidenceError("canonical dependency manifest has invalid Python runtime identity")
    name = runtime.get("distributionName")
    if (not isinstance(name, str) or re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", name) is None
            or runtime.get("version") != tool["version"]
            or runtime.get("platform") != "osx-arm64" or runtime.get("pythonABI") != "cp312"):
        raise EvidenceError("canonical dependency manifest has invalid Python runtime identity")
    pins = runtime.get("basePackageSpecs")
    if (not isinstance(pins, list) or not pins or tool["packageSpec"] not in pins
            or any(not isinstance(pin, str) or re.fullmatch(r"[^\s=:]+::[^\s=]+=[^\s=]+=[^\s=]+", pin) is None for pin in pins)):
        raise EvidenceError("canonical Python runtime requires exact base package pins")
    python_pins = [pin.split("::", 1)[1].split("=") for pin in pins if pin.split("::", 1)[1].split("=")[0] == "python"]
    if len(python_pins) != 1 or not python_pins[0][1].startswith("3.12."):
        raise EvidenceError("canonical Python runtime ABI does not match its base package")
    resource = runtime.get("requirementsResource")
    checksum = runtime.get("requirementsSHA256")
    if (not isinstance(resource, str) or re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]*", resource) is None
            or not isinstance(checksum, str) or re.fullmatch(r"[a-fA-F0-9]{64}", checksum) is None):
        raise EvidenceError("canonical Python runtime lacks a safe hash-bound requirements resource")
    wheel_source = runtime.get("releaseWheelSource")
    if wheel_source is not None:
        if (not isinstance(wheel_source, dict)
                or not isinstance(wheel_source.get("url"), str)
                or re.fullmatch(r"https://github\.com/[A-Za-z0-9._+-]+/[A-Za-z0-9._+-]+/releases/download/[A-Za-z0-9._+-]+/[A-Za-z0-9._+-]+\.whl", wheel_source["url"]) is None
                or any(not isinstance(wheel_source.get(field), str)
                       or re.fullmatch(r"[a-fA-F0-9]{" + str(length) + r"}", wheel_source[field]) is None
                       for field, length in [("sha256", 64), ("sourceRevision", 40), ("upstreamRevision", 40)])):
            raise EvidenceError("canonical Python release wheel requires a public pinned artifact and source revisions")
    requirements_record = file_record(manifest_path.parent / resource, source_root)
    if requirements_record["sha256"] != checksum.lower():
        raise EvidenceError("canonical Python requirements checksum differs from its manifest pin")


def canonical_dependency_manifest(contract):
    """Bind actual repository pins, never a caller-labelled installed receipt."""
    configured_root = getattr(contract, "sourceRoot", Path(__file__).resolve().parents[2])
    if configured_root is None:
        raise EvidenceError("canonical dependency manifest requires a loaded contract source root")
    source_root = Path(configured_root).resolve()
    path = source_root / MANAGED_LOCK_RELATIVE
    record = file_record(path, source_root)  # Reject symlinks and mutation while hashing.
    data = read_json(path)
    if any(not isinstance(data.get(key), str) or not data[key].strip() for key in ("packID", "version", "dependencySet")):
        raise EvidenceError("canonical dependency manifest lacks package identity and pins")
    tools = data.get("tools")
    pack_tools = data.get("packTools", [])
    if not isinstance(tools, list) or not tools or not isinstance(pack_tools, list):
        raise EvidenceError("canonical dependency manifest lacks tool pins")
    seen = set()
    for tool in tools + pack_tools:
        if isinstance(tool, dict) and tool.get("localBinary") is True:
            # The local Apple Silicon vg build is not a conda package. Reject hybrid
            # or unknown recipes instead of exempting an arbitrary package from pinning.
            identity = (tool.get("packID"), tool.get("id"))
            if (identity != ("pangenomics", "vg") or tool not in pack_tools or tool in tools
                    or identity in seen or tool.get("environment") != "vg" or tool.get("executables") != ["vg"]
                    or not isinstance(tool.get("version"), str) or not re.fullmatch(r"\d+\.\d+\.\d+", tool["version"])
                    or any(key in tool for key in ("packageSpec", "sourceBuild", "pythonRuntime"))
                    or any(item.get("packID") == "pangenomics" and item.get("id") == "vg"
                           for item in data.get("explicitLocks", []))):
                raise EvidenceError("canonical dependency manifest has invalid local vg pin")
            seen.add(identity)
            continue
        if not isinstance(tool, dict) or any(not isinstance(tool.get(key), str) or not tool[key].strip() for key in ("id", "version", "environment", "packageSpec")):
            raise EvidenceError("canonical dependency manifest has incomplete tool pins")
        spec = tool["packageSpec"]
        if re.fullmatch(r"[^\s=:]+::[^\s=]+=[^\s=]+=[^\s=]+", spec) is None:
            raise EvidenceError("canonical dependency manifest requires exact version/build pins")
        if tool.get("pythonRuntime") is not None:
            validate_python_runtime_pin(tool, source_root, path)
        elif spec.split("=", 2)[1] != tool["version"]:
            raise EvidenceError("canonical dependency manifest requires exact version/build pins")
        executables = tool.get("executables")
        if not isinstance(executables, list) or not executables or any(not isinstance(value, str) or not value for value in executables):
            raise EvidenceError("canonical dependency manifest lacks pinned executable names")
        if "packID" in tool and (not isinstance(tool["packID"], str) or not tool["packID"].strip()):
            raise EvidenceError("canonical dependency manifest has invalid pack identity")
        identity = (tool.get("packID", data["packID"]), tool["id"])
        if identity in seen:
            raise EvidenceError("canonical dependency manifest contains duplicate tool pins")
        seen.add(identity)
    if file_record(path, source_root) != record:
        raise EvidenceError("canonical dependency manifest changed while validating")
    return path, record


def verify_manifest(path, digest, source, channel, contract):
    path = Path(path)
    root = path.parent
    if file_record(path, root)["sha256"] != digest:
        raise EvidenceError("gate manifest digest changed")
    manifest = read_json(path)
    if manifest.get("schemaVersion") not in (1, 2) or manifest.get("channel") != channel or not same_source(manifest.get("source", {}), source):
        raise EvidenceError("gate manifest identity does not match candidate")
    files = {}
    for record in manifest.get("files", []):
        relative = Path(record["path"])
        if relative.is_absolute() or ".." in relative.parts or str(relative) in files:
            raise EvidenceError("gate evidence path is unsafe or duplicated")
        if file_record(root / relative, root) != record:
            raise EvidenceError("gate evidence file digest changed")
        files[str(relative)] = record
    policy = getattr(contract.gates, "dependencyPolicy", "installed")
    if policy not in ("installed", "manifest"):
        raise EvidenceError("unknown gate dependency evidence policy")
    if manifest["schemaVersion"] == 1:
        if policy != "installed":
            raise EvidenceError("legacy installed receipt cannot satisfy lock-manifest policy")
        dependency = manifest.get("dependencyReceipt", {})
    else:
        typed = manifest.get("dependencyEvidence", {})
        expected_kind = "lock-manifest" if policy == "manifest" else "installed-receipt"
        if typed.get("kind") != expected_kind or not manifest.get("dependencySourcePath"):
            raise EvidenceError("gate dependency evidence kind differs from contract")
        dependency = typed.get("file", {})
    if not dependency or files.get(dependency.get("path")) != dependency:
        raise EvidenceError("gate dependency evidence is absent")
    if policy == "manifest":
        canonical_path, canonical_record = canonical_dependency_manifest(contract)
        if manifest.get("dependencySourcePath") != str(canonical_path):
            raise EvidenceError("gate dependency source differs from canonical repository manifest")
        if any(dependency.get(key) != canonical_record[key] for key in ("sha256", "sizeBytes")):
            raise EvidenceError("gate dependency bytes differ from canonical repository manifest")
    results = []
    for record in manifest.get("results", []):
        if files.get(record.get("path")) != record:
            raise EvidenceError("gate result is not bound to manifest")
        result_path = root / record["path"]
        result = read_json(result_path)
        validate_result(result, source)
        records = result_files(result)
        if not records:
            raise EvidenceError("gate logs are absent")
        for item in records:
            relative = (result_path.parent / item["path"]).relative_to(root).as_posix()
            if files.get(relative) != {**item, "path": relative}:
                raise EvidenceError("gate log is not bound to manifest")
        verify_sdk_stdout(result, result_path)
        results.append(result)
    expected = [("python-unittest", {"modules": list(contract.gates.focusedReleaseTests)})]
    expected += [("swift", canonical_tier_options(step.tier, step.requireTools)) for step in contract.gates.for_channel(channel)]
    if len(results) != len(expected):
        raise EvidenceError("candidate lacks required gates")
    for result, (kind, options) in zip(results, expected):
        if result["kind"] != kind or any(result.get("options", {}).get(key) != value for key, value in options.items()):
            raise EvidenceError("candidate gate selection differs from release contract")
    return manifest


def create_manifest(directory, source, channel, results, dependency_receipt, contract):
    directory = Path(directory)
    policy = getattr(contract.gates, "dependencyPolicy", "installed")
    if policy not in ("installed", "manifest"):
        raise EvidenceError("unknown gate dependency evidence policy")
    if policy == "manifest":
        canonical_path, _ = canonical_dependency_manifest(contract)
        if Path(dependency_receipt).resolve() != canonical_path:
            raise EvidenceError("dependency input must be the canonical repository manifest")
    filename = "dependency-manifest.json" if policy == "manifest" else "dependency-receipt.json"
    shutil.copyfile(dependency_receipt, directory / filename)
    manifest = {"schemaVersion": 2, "source": source, "channel": channel,
                "results": [file_record(path, directory) for path in results],
                "dependencyEvidence": {"kind": "lock-manifest" if policy == "manifest" else "installed-receipt",
                                       "file": file_record(directory / filename, directory)},
                "dependencySourcePath": str(Path(dependency_receipt).resolve()),
                "files": [file_record(path, directory) for path in sorted(directory.rglob("*")) if path.is_file()]}
    path = directory / "manifest.json"
    write_json(path, manifest)
    digest = file_record(path, directory)["sha256"]
    verify_manifest(path, digest, source, channel, contract)
    return path, digest


def retain_manifest(path, digest, destination, source, channel, contract):
    manifest = verify_manifest(path, digest, source, channel, contract)
    destination = Path(destination)
    if destination.exists():
        verify_manifest(destination / "manifest.json", digest, source, channel, contract)
        return
    # Stage the verified bytes and check the copy before publishing its directory.
    import tempfile
    stage = Path(tempfile.mkdtemp(prefix=".gate-evidence-", dir=destination.parent))
    try:
        for record in manifest["files"]:
            target = stage / record["path"]
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(Path(path).parent / record["path"], target)
        shutil.copyfile(path, stage / "manifest.json")
        verify_manifest(stage / "manifest.json", digest, source, channel, contract)
        stage.rename(destination)
    finally:
        if stage.exists():
            shutil.rmtree(stage)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    swift = sub.add_parser("swift")
    swift.add_argument("--tier", default="full")
    swift.add_argument("--profile")
    swift.add_argument("--workers", type=int, choices=range(1, 9))
    swift.add_argument("--filter", default="")
    swift.add_argument("--skip", default="")
    swift.add_argument("--parallel", action="store_true")
    swift.add_argument("--require-tools", action="store_true")
    swift.add_argument("--load-flake", action="append", default=[], metavar="TEST",
                       help="A test of KNOWN_LOAD_FLAKES in full-suite-gate.sh, as Target.Class/test. It still runs. "
                            "When it is the only failure of the primary attempt, it runs once more alone, and a pass "
                            "there leaves the run green and names the test as a load flake in the evidence.")
    swift.add_argument("--full-tier-bundle", action="append", default=[], metavar="BUNDLE",
                       help="A test bundle of FULL_TIER_BUNDLES in full-suite-gate.sh, in its order. With --tier full "
                            "each bundle runs as its own attempt under its own bound, then Swift Testing.")
    swift.add_argument("--bundles", type=lambda value: value.split(","), default=None, metavar="A,B",
                       help="With --tier full, run only these bundles of FULL_TIER_BUNDLES (or swift-testing), in its "
                            "order, each as its own attempt.")
    swift.add_argument("--rerun-of", default=None, metavar="RESULT",
                       help="With --bundles, the gate.result.json of the whole full-tier run these bundles answer.")
    swift.add_argument("--timeout-seconds", type=int, default=None,
                        help="Overall wall-clock budget for the primary test-runner attempt. "
                             "Overrides the tier default in DEFAULT_TIER_TIMEOUT_SECONDS; "
                             "a hung test is killed (process group SIGTERM then SIGKILL) and the "
                             "gate fails with intervention=timeout rather than hanging forever. "
                             "A run split by class keeps it as the budget of all its classes together.")
    swift.add_argument("--class-timeout-seconds", type=int, default=None,
                       help="Bound for each class of a serial run. Overrides DEFAULT_CLASS_TIMEOUT_SECONDS "
                            "and splits the serial run into one attempt a class; a class that runs out "
                            "is killed with its process tree and named, and the next class runs.")
    swift.add_argument("gate_argv", nargs=argparse.REMAINDER)
    python = sub.add_parser("python")
    python.add_argument("tests", nargs="+")
    for command in (swift, python):
        command.add_argument("--root", required=True)
        command.add_argument("--output", required=True)
    coverage = sub.add_parser(
        "unit-evidence",
        help="Exit 0 when retained unit-tier evidence covers every commit, exactly or "
             "through release-neutral paths; print one line per commit.")
    coverage.add_argument("--root", required=True)
    coverage.add_argument("--commit", action="append", required=True)
    coverage.add_argument("--logs", help="One gate log folder to search instead of every worktree's .build/gate-logs.")
    coverage.add_argument("--wait", action="store_true",
                          help="Before reporting, wait for a unit-tier run whose result decides an uncovered "
                               "commit, then for any other gate run using this checkout's build folder. "
                               "Exit 4 if one outlasts --wait-seconds.")
    coverage.add_argument("--wait-seconds", type=float, default=GATE_RUN_BUDGET_SECONDS, help=argparse.SUPPRESS)
    coverage.add_argument("--poll-seconds", type=float, default=30.0, help=argparse.SUPPRESS)
    full = sub.add_parser(
        "full-evidence",
        help="Exit 0 when a green full-tier record covers every commit, exactly, through release-neutral paths "
             "or through green reruns of the bundles whose test folders changed or ran red; print one line per commit.")
    full.add_argument("--root", required=True)
    full.add_argument("--commit", action="append", required=True)
    full.add_argument("--logs", help="One gate log folder to search instead of every worktree's .build/gate-logs.")
    base = sub.add_parser(
        "rerun-base",
        help="Exit 0 when a run of named bundles can answer the whole full-tier run in RESULT, and 64 with the reason "
             "when it cannot, as a run with a timed-out or unrun bundle, a watchdog or a changed checkout.")
    base.add_argument("result", metavar="RESULT")
    args = parser.parse_args()
    try:
        if args.command == "rerun-base":
            return run_rerun_base(args)
        if args.command == "unit-evidence":
            return run_unit_evidence(args)
        if args.command == "full-evidence":
            return run_full_evidence(args)
        return run_swift_gate(args) if args.command == "swift" else run_python_gate(args)
    except (EvidenceError, OSError, ValueError) as error:
        print("GATE FAIL: " + str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
