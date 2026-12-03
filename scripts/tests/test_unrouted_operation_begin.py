"""The unrouted-operation-begin ratchet (GitHub issue 37, lane GH37-1).

Every OperationCenter.begin(...) that a project window starts passes routeContext:, so the project's own
Operations panel lists its row and no other project's panel does. A row with no context shows in every panel,
so the ratchet counts the calls that name operationType: and not routeContext:, skipping string literals and
comments while it matches parentheses. A file on the script's allow list begins app-wide work and is not counted.

Each test builds a throwaway repo layout in a temporary folder and copies the script into it, so nothing
touches the real repository.
"""

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1]
SCRIPT = SCRIPTS / "ratchets" / "unrouted-operation-begin.sh"
HELPER = SCRIPTS / "ratchets" / "ratchet_baseline.py"

ALLOWED_PATH = "Sources/LungfishApp/Views/PluginManager/PluginManagerViewModel+OperationBegin.swift"

UNROUTED = """\
func run() {
    let result = OperationCenter.shared.begin(
        title: "Export",
        detail: "d",
        operationType: .export,
        cliCommand: nil
    )
}
"""

ROUTED = """\
func run() {
    let result = OperationCenter.shared.begin(
        title: "Export",
        detail: "d",
        operationType: .export,
        cliCommand: nil,
        routeContext: context
    )
}
"""


class UnroutedOperationBeginTests(unittest.TestCase):
    def setUp(self):
        self.assertTrue(SCRIPT.is_file(), f"{SCRIPT.relative_to(SCRIPTS.parent)} is missing")
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)

    def make(self, files, baseline="0\n"):
        folder = self.root / "scripts" / "ratchets"
        folder.mkdir(parents=True, exist_ok=True)
        shutil.copy(SCRIPT, folder / SCRIPT.name)
        shutil.copy(HELPER, folder / HELPER.name)
        if baseline is not None:
            (folder / "unrouted-operation-begin.baseline").write_text(baseline, encoding="utf-8")
        for relative, text in files.items():
            path = self.root / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        return folder / SCRIPT.name

    def run_script(self, script, *arguments):
        return subprocess.run([sys.executable, str(script), *arguments], capture_output=True, text=True)

    def test_an_unrouted_begin_fails_and_is_named(self):
        script = self.make({"Sources/LungfishApp/Views/Viewer/A.swift": UNROUTED})
        result = self.run_script(script)
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("Sources/LungfishApp/Views/Viewer/A.swift:2", result.stderr)

    def test_a_routed_begin_passes(self):
        script = self.make({"Sources/LungfishApp/Views/Viewer/A.swift": ROUTED})
        result = self.run_script(script)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("0 call sites", result.stdout)

    def test_an_allow_listed_file_is_not_counted(self):
        script = self.make({ALLOWED_PATH: UNROUTED})
        result = self.run_script(script, "--print")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("TOTAL 0", result.stdout)
        self.assertEqual(self.run_script(script).returncode, 0)

    def test_a_title_holding_parentheses_and_quotes_still_parses(self):
        source = """\
func run(names: [String]) {
    _ = center.begin(
        title: "Export (3 of 5) \\(names.joined(separator: ", ")) )",
        detail: "operationType: and routeContext: in a string",
        operationType: .export,
        cliCommand: nil,
        routeContext: context
    )
}
"""
        script = self.make({"Sources/LungfishApp/A.swift": source})
        result = self.run_script(script, "--print")
        self.assertIn("TOTAL 0", result.stdout)

    def test_a_title_that_names_routeContext_is_not_a_route(self):
        source = """\
func run() {
    _ = center.begin(
        title: "Export routeContext: (not a label)",
        detail: "d",
        operationType: .export,
        cliCommand: nil
    )
}
"""
        script = self.make({"Sources/LungfishApp/A.swift": source})
        result = self.run_script(script, "--print")
        self.assertIn("Sources/LungfishApp/A.swift:2", result.stdout)
        self.assertIn("TOTAL 1", result.stdout)

    def test_a_begin_with_no_operationType_and_a_commented_begin_are_not_counted(self):
        source = """\
func run() {
    // center.begin(title: "x", operationType: .export, cliCommand: nil)
    /* center.begin(operationType: .export) */
    other.begin(title: "x")
}
"""
        script = self.make({"Sources/LungfishApp/A.swift": source})
        result = self.run_script(script, "--print")
        self.assertIn("TOTAL 0", result.stdout)

    def test_print_lists_each_site_and_the_total(self):
        script = self.make({
            "Sources/LungfishApp/A.swift": UNROUTED,
            "Sources/LungfishApp/B.swift": ROUTED,
            "Sources/LungfishKit/C.swift": UNROUTED,
        })
        result = self.run_script(script, "--print")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Sources/LungfishApp/A.swift:2", result.stdout)
        self.assertIn("Sources/LungfishKit/C.swift:2", result.stdout)
        self.assertNotIn("B.swift", result.stdout)
        self.assertIn("TOTAL 2", result.stdout)

    def test_the_count_may_not_rise_above_the_baseline_and_update_records_it(self):
        script = self.make({"Sources/LungfishApp/A.swift": UNROUTED})
        self.assertEqual(self.run_script(script, "--update").returncode, 0)
        baseline = script.with_name("unrouted-operation-begin.baseline")
        self.assertEqual(baseline.read_text(encoding="utf-8"), "1\n")
        self.assertEqual(self.run_script(script).returncode, 0)
        (self.root / "Sources/LungfishApp/B.swift").write_text(UNROUTED, encoding="utf-8")
        self.assertEqual(self.run_script(script).returncode, 1)

    def test_a_missing_baseline_fails(self):
        script = self.make({"Sources/LungfishApp/A.swift": ROUTED}, baseline=None)
        self.assertEqual(self.run_script(script).returncode, 1)


if __name__ == "__main__":
    unittest.main()
