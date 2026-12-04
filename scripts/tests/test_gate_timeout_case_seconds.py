#!/usr/bin/env python3
"""A timeout note names the case that was running at the kill and the seconds it had run (GATE-TIMEOUT-NAMES-CASE).

The runner starts a whole class or bundle and kills it when its bound runs out. The case that is running then may have
started a moment before, so a note that names the case alone reads as if the case hung. The runner reads the log that
the process writes while it waits, and it stamps each case's start line with its own clock, the one that times the
bound. The seconds come from the case's stamp to the kill. The record also holds the seconds the case took in the newest
green unit record that has it (`usualCases`, GATE-TIMEOUT-USUAL-SECONDS, tested in test_gate_usual_seconds.py)."""
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts/release"))
import gate_evidence as GATE  # noqa: E402

CASE = "Fixture.FooTests/testSlow"
STAND_IN = """
import signal
print("Test Case '-[Fixture.FooTests testFast]' started.", flush=True)
print("Test Case '-[Fixture.FooTests testFast]' passed (0.001 seconds).", flush=True)
print("Test Case '-[Fixture.FooTests testSlow]' started.", flush=True)
signal.pause()
"""


class GateTimeoutCaseSecondsTests(unittest.TestCase):
    def test_a_killed_run_keeps_the_case_it_was_in_with_the_seconds_it_had_run(self):
        with tempfile.TemporaryDirectory() as folder:
            record = GATE.command_record([sys.executable, "-S", "-c", STAND_IN], folder, Path(folder), "hang",
                                         timeout_seconds=4)
        self.assertEqual(record["intervention"], "timeout")
        self.assertEqual(list(record.get("runningCases", {})), [CASE], "The case that ended is not kept")
        seconds = record["runningCases"][CASE]
        self.assertTrue(0 < seconds <= record["wallTimeSeconds"], "The case had run for part of the run: %r" % seconds)

    def test_a_run_that_ends_by_itself_keeps_no_running_case(self):
        with tempfile.TemporaryDirectory() as folder:
            record = GATE.command_record([sys.executable, "-S", "-c", STAND_IN.replace("signal.pause()", "")], folder,
                                         Path(folder), "done", timeout_seconds=30)
        self.assertIsNone(record["intervention"])
        self.assertNotIn("runningCases", record, "Only a killed run holds the cases it was in")

    def test_case_starts_are_stamped_when_the_runner_reads_them_and_dropped_when_the_case_ends(self):
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "runner.log"
            running, offset, pending = {}, 0, ""
            log.write_text("Test Case '-[A.B one]' started.\nTest Case '-[A.B one]' passed (0.1 seconds).\n"
                           "Test Case '-[A.B two]' started.\nTest Case '-[A.B th")
            offset, pending = GATE.note_case_starts(log, offset, pending, running, 1.0)
            self.assertEqual(running, {"A.B/two": 1.0}, "A case that ended is dropped, and a half line waits")
            with log.open("a") as stream:
                stream.write("ree]' started.\n")
            offset, pending = GATE.note_case_starts(log, offset, pending, running, 2.5)
            self.assertEqual(running, {"A.B/two": 1.0, "A.B/three": 2.5}, "A case keeps the first reading of its start")
            with log.open("a") as stream:
                stream.write("Test Case '-[A.B two]' failed (3.2 seconds).\n")
            GATE.note_case_starts(log, offset, pending, running, 4.0)
            self.assertEqual(running, {"A.B/three": 2.5})

    def test_a_log_that_is_gone_adds_nothing(self):
        running = {"A.B/c": 1.0}
        self.assertEqual(GATE.note_case_starts(Path("/nonexistent/runner.log"), 7, "half", running, 2.0), (7, "half"))
        self.assertEqual(running, {"A.B/c": 1.0})

    def test_the_note_gives_the_seconds_each_unfinished_case_had_run(self):
        result = {"unfinishedTests": [CASE], "runningCases": {CASE: 0.8}}
        self.assertEqual(GATE.unfinished_where(result), CASE + " (running for 0.8 s)")
        self.assertEqual(GATE.unfinished_where({"unfinishedTests": ["A.B/c"]}), "A.B/c",
                         "A run that the runner did not time keeps the bare name")
        self.assertEqual(GATE.unfinished_where({"unfinishedTests": []}), "a case the log does not name")


if __name__ == "__main__":
    unittest.main()
