"""The gate's timeout note says how long the case usually takes (GATE-TIMEOUT-USUAL-SECONDS, backlog-later tsv:326).

A case that a bound killed was named with the seconds it had run, and nothing held the seconds the same case takes in a
green run, so a person could not tell a hang from a slow case. The record of a killed command now carries the case's time
from the newest green unit-tier record under the gate logs (`usualCases`), and the note adds it. A case that no green
record holds keeps the note it had. These tests build fixture records and run a real command that is killed in a case.
"""
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from scripts.tests.test_full_suite_gate_tiers import GATE

CASE = "LungfishAppTests.SlowTests/testSlowCase"


def case_log(seconds):
    return (f"Test Case '-[LungfishAppTests.SlowTests testSlowCase]' started.\n"
            f"Test Case '-[LungfishAppTests.SlowTests testSlowCase]' passed ({seconds} seconds).\n")


def write_record(logs, name, *, green, seconds, modified):
    """One gate record folder with its result and the runner log the result names."""
    directory = logs / name
    directory.mkdir(parents=True)
    (directory / "attempt.log").write_text(case_log(seconds))
    result = {"kind": "swift", "options": GATE.canonical_tier_options("unit", False),
              "source": {"clean": True, "commit": "a" * 40}, "authorized": green,
              "attempts": [{"role": "authoritative", "files": [{"path": "attempt.log"}]}]}
    path = directory / "gate.result.json"
    path.write_text(json.dumps(result))
    os.utime(path, (modified, modified))


class UsualCaseSecondsTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp(prefix="usual-seconds-"))
        self.addCleanup(lambda: __import__("shutil").rmtree(self.root, ignore_errors=True))
        self.logs = self.root / ".build" / "gate-logs"
        self.logs.mkdir(parents=True)
        # The green verdict is `authorized`, which validate_result earns on a full record. The fixture holds only what the
        # lookup reads, so the validator is not what these tests exercise.
        patcher = mock.patch.object(GATE, "validate_result")
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_the_usual_seconds_come_from_the_newest_green_record_and_not_a_newer_red_one(self):
        write_record(self.logs, "green-old", green=True, seconds="9.000", modified=1_000)
        write_record(self.logs, "green-new", green=True, seconds="12.345", modified=2_000)
        write_record(self.logs, "red-newest", green=False, seconds="99.900", modified=3_000)
        self.assertEqual(GATE.usual_case_seconds(self.root, CASE), 12.345)

    def test_no_green_record_gives_no_usual_seconds_and_the_note_is_as_it_was(self):
        write_record(self.logs, "red-only", green=False, seconds="99.900", modified=3_000)
        self.assertIsNone(GATE.usual_case_seconds(self.root, CASE))
        result = {"unfinishedTests": [CASE], "runningCases": {CASE: 61.0}}
        self.assertEqual(GATE.unfinished_where(result), f"{CASE} (running for 61.0 s)")

    def test_the_note_adds_the_usual_seconds_to_the_seconds_the_case_had_run(self):
        result = {"unfinishedTests": [CASE], "runningCases": {CASE: 61.0}, "usualCases": {CASE: 12.345}}
        self.assertEqual(GATE.unfinished_where(result), f"{CASE} (running for 61.0 s, usually 12.3 s)")

    def test_a_command_killed_in_a_case_records_the_cases_usual_seconds(self):
        write_record(self.logs, "green", green=True, seconds="12.345", modified=2_000)
        hang = ("import time\n"
                "print(\"Test Case '-[LungfishAppTests.SlowTests testSlowCase]' started.\", flush=True)\n"
                "time.sleep(60)\n")
        directory = self.root / "attempt"
        directory.mkdir()
        record = GATE.command_record([sys.executable, "-S", "-c", hang], self.root, directory, "hang",
                                     timeout_seconds=4)
        self.assertEqual(record["intervention"], "timeout")
        self.assertEqual(list(record["runningCases"]), [CASE])
        self.assertEqual(record["usualCases"], {CASE: 12.345})


if __name__ == "__main__":
    unittest.main()
