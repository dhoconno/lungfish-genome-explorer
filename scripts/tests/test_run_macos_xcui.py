#!/usr/bin/env python3
"""scripts/testing/run-macos-xcui.sh leaves the tracked Package.resolved files as it found them (XCUI-RESOLVED-REWRITE).

The script builds with xcodebuild, which resolves the project's packages and rewrites the resolved files that the
repository tracks, so a run used to leave the tree changed. These cases run a copy of the script in a made-up checkout,
with stand-ins for swift and xcodebuild first on the PATH, so no real build, window or automation prompt is involved.
PlistBuddy is the real macOS tool that the script calls on the .xctestrun file."""
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PLIST_BUDDY = Path("/usr/libexec/PlistBuddy")
ROOT_RESOLVED = "Package.resolved"
WORKSPACE_RESOLVED = "Lungfish.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

XCODEBUILD = """#!/bin/bash
# The real build-for-testing resolves the packages, rewrites the tracked resolved files and leaves an .xctestrun file.
case "$1" in
build-for-testing)
  while [ $# -gt 0 ]; do [ "$1" = "-derivedDataPath" ] && derived="$2"; shift; done
  printf 'rewritten by xcodebuild\\n' > "$FAKE_CHECKOUT/Package.resolved"
  printf 'rewritten by xcodebuild\\n' > "$FAKE_CHECKOUT/Lungfish.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
  mkdir -p "$derived/Build/Products"
  cp "$FAKE_XCTESTRUN" "$derived/Build/Products/Lungfish.xctestrun"
  touch "$derived/rewrote"
  ;;
test-without-building) exit "${FAKE_TEST_EXIT:-0}" ;;
esac
"""
SWIFT = """#!/bin/bash
for argument in "$@"; do [ "$argument" = "--show-bin-path" ] && echo "$FAKE_BIN"; done
exit 0
"""


@unittest.skipUnless(PLIST_BUDDY.exists(), "the script reads the .xctestrun file with PlistBuddy, a macOS tool")
class RunMacosXcuiTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name).resolve()
        self.checkout = self.folder / "checkout"
        script = self.checkout / "scripts/testing/run-macos-xcui.sh"
        script.parent.mkdir(parents=True)
        shutil.copy2(ROOT / "scripts/testing/run-macos-xcui.sh", script)
        helper = self.checkout / "scripts/release/swiftpm_build.py"
        helper.parent.mkdir(parents=True)
        helper.write_text("print('--skip-update')\n")
        for name in (ROOT_RESOLVED, WORKSPACE_RESOLVED):
            (self.checkout / name).parent.mkdir(parents=True, exist_ok=True)
            (self.checkout / name).write_bytes(b"tracked " + name.encode() + b"\n")
        self.tracked = {name: (self.checkout / name).read_bytes() for name in (ROOT_RESOLVED, WORKSPACE_RESOLVED)}
        bin_folder = self.folder / "bin"
        bin_folder.mkdir()
        for name, text in (("xcodebuild", XCODEBUILD), ("swift", SWIFT)):
            (bin_folder / name).write_text(text)
            (bin_folder / name).chmod(0o755)
        products = self.folder / "products"
        products.mkdir()
        (products / "lungfish-cli").write_text("#!/bin/bash\n")
        (products / "lungfish-cli").chmod(0o755)
        self.xctestrun = self.folder / "Lungfish.xctestrun"
        self.xctestrun.write_bytes(plistlib.dumps({"LungfishXCUITests": {
            "DependentProductPaths": ["/x/Lungfish.app"], "EnvironmentVariables": {}}}))

    def run_script(self, test_exit=0):
        environment = {**os.environ, "PATH": "%s:%s" % (self.folder / "bin", os.environ["PATH"]),
                       "FAKE_CHECKOUT": str(self.checkout), "FAKE_XCTESTRUN": str(self.xctestrun),
                       "FAKE_BIN": str(self.folder / "products"), "FAKE_TEST_EXIT": str(test_exit),
                       "LUNGFISH_XCUI_DERIVED_DATA_PATH": str(self.folder / "dd"), "LUNGFISH_XCUI_SKIP_CLI_BUILD": "1"}
        for name in ("LUNGFISH_RELEASE_SMOKE_FIXTURES", "TEST_RUNNER_LUNGFISH_RELEASE_SMOKE_FIXTURES"):
            environment.pop(name, None)
        return subprocess.run(["bash", str(self.checkout / "scripts/testing/run-macos-xcui.sh")], env=environment,
                              capture_output=True, text=True, timeout=120)

    def assert_tracked_files_as_found(self):
        self.assertTrue((self.folder / "dd/rewrote").is_file(), "The stand-in build ran and rewrote the files")
        for name, content in self.tracked.items():
            self.assertEqual((self.checkout / name).read_bytes(), content, name + " is as the run found it")

    def test_a_run_leaves_the_tracked_resolved_files_as_it_found_them(self):
        done = self.run_script()
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertTrue((self.folder / "dd/Build/Products/Lungfish.patched.xctestrun").is_file(), "The run reached its tests")
        self.assert_tracked_files_as_found()

    def test_a_failed_run_puts_them_back_and_keeps_its_exit_status(self):
        done = self.run_script(test_exit=65)
        self.assertEqual(done.returncode, 65, done.stderr)
        self.assert_tracked_files_as_found()


if __name__ == "__main__":
    unittest.main()
