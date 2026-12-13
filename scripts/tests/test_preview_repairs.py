"""A reviewed Preview repair can reuse only unaffected, green unit results."""
import hashlib
import json
import subprocess
import sys
from types import SimpleNamespace
from unittest import mock

from scripts.tests.test_unit_evidence_inheritance import InheritanceTestCase, gate, NEUTRAL, ROOT

import preview_checks
import release


class PreviewRepairTests(InheritanceTestCase):
    folder = "Tests/FixtureTests/SampleTests.swift"
    ui = "Tests/LungfishXCUITests/WindowTests.swift"

    def setUp(self):
        super().setUp()
        self.base = self.repo.commit("tested", {
            self.folder: "class SampleTests {}\n", self.ui: "old\n",
            "Package.swift": '.testTarget(name: "FixtureTests"),\n',
        })
        self.repo.evidence(self.base, "green")
        self.repo.edit("green", self.name_case)

    @staticmethod
    def name_case(d):
        h = d["attempts"][0]["harnesses"]["xctest"]
        for key in ("completedTests", "selectedTests"):
            h[key] = ["FixtureTests.SampleTests/testA"]

    def approve(self, head, target="FixtureTests"):
        path = self.repo.logs / "preview-reviews" / (head + ".md")
        path.parent.mkdir(exist_ok=True)
        def digest(name):
            record = self.repo.logs / name / "gate.result.json"
            return hashlib.sha256(record.read_bytes()).hexdigest() if record.exists() else "pending"
        hashes = digest("green") + (" " + digest("target") if target != "LungfishXCUITests" else "")
        path.write_text(f"PREVIEW-REPAIR: PASS {self.base} {head} {target}\nEvidence {hashes}\nReview of the assertion and scope.\n")
        return path

    def rerun(self, head, name="target"):
        opts = dict(gate.canonical_tier_options("unit", False), tier="unit-target", filter=r"^FixtureTests\.")
        self.repo.evidence(head, name, options=opts)
        def update(d):
            self.name_case(d)
            d["attempts"][0]["argv"].extend(["--filter", opts["filter"], "--skip", opts["skip"], "--parallel"])
        self.repo.edit(name, update)

    def preview(self, head):
        return gate.preview_unit_evidence(self.repo.root, head, NEUTRAL)

    def test_target_selector_preserves_unit_exclusions_and_is_not_a_unit_run(self):
        script = str(ROOT / "scripts/full-suite-gate.sh")
        args = ["bash", script, "--tier", "unit", "--unit-target", "FixtureTests", "--describe-selection"]
        self.assertEqual(json.loads(subprocess.check_output(args)), dict(
            gate.canonical_tier_options("unit", False), tier="unit-target", filter=r"^FixtureTests\."))
        self.assertNotEqual(subprocess.run(args + ["--timeout-seconds", "60"], capture_output=True).returncode, 0)
        for bad in ("A|BTests", "", ".*", "FixtureTests/one"):
            self.assertNotEqual(subprocess.run(args[:-2] + [bad, args[-1]], capture_output=True).returncode, 0)

    def test_requires_review_and_complete_rerun_without_changing_stable_evidence(self):
        head = self.repo.commit("repair", {self.folder: "class SampleTests { }\n"})
        self.assertIsNone(self.preview(head))
        review = self.approve(head)
        self.assertIsNone(self.preview(head))
        self.rerun(head)
        self.assertIsNone(self.preview(head))
        self.approve(head)
        result = self.preview(head)
        self.assertEqual(result["kind"], "reviewed-repair")
        self.assertEqual(result["candidateCommit"], head)
        self.assertEqual(result["gatedCommit"], self.base)
        self.assertEqual(len(result["supplements"]), 2)
        self.assertIsNone(self.find(head))
        review.write_text("PREVIEW-REPAIR: PASS wrong\n")
        self.assertIsNone(self.preview(head))

    def test_ui_only_inherits_but_an_exact_red_wins(self):
        head = self.repo.commit("driver", {self.ui: "new\n"})
        self.approve(head, "LungfishXCUITests")
        self.assertEqual(self.preview(head)["kind"], "reviewed-repair")
        self.assertIsNone(self.find(head))
        self.repo.evidence(head, "exact", authorized=False)
        self.assertEqual(self.preview(head)["kind"], "red")

    def test_red_parent_blocks_and_no_chaining(self):
        head = self.repo.commit("driver", {self.ui: "new\n"})
        self.approve(head, "LungfishXCUITests")
        self.repo.edit("green", lambda d: d.update(authorized=False))
        self.assertIsNone(self.preview(head))
        self.repo.edit("green", lambda d: d.update(authorized=True))
        self.base = head
        later = self.repo.commit("second", {self.ui: "again\n"})
        self.approve(later, "LungfishXCUITests")
        self.assertIsNone(self.preview(later))

    def test_source_shared_support_replay_new_file_and_mixed_targets_require_whole_tier(self):
        for path in ("Sources/x.swift", "config/other.json", "Tests/Support/Utilities.swift",
                     "Tests/FixtureTests/OtherReplayTests.swift", "Tests/FixtureTests/AddedTests.swift", self.ui):
            with self.subTest(path=path):
                self.repo.git("checkout", "-q", "--detach", self.base)
                head = self.repo.commit("mixed", {self.folder: "class SampleTests { }\n", path: "change\n"})
                self.approve(head)
                self.assertIsNone(self.preview(head))

    def test_new_skip_removed_case_wrong_command_or_failed_rerun_cannot_authorize(self):
        head = self.repo.commit("repair", {self.folder: "class SampleTests { }\n"})
        self.approve(head)
        self.rerun(head)
        self.approve(head)
        valid = json.loads((self.repo.logs / "target/gate.result.json").read_text())
        for change in ("skip", "missing", "command", "failure"):
            def fault(d):
                h = d["attempts"][0]["harnesses"]["xctest"]
                if change == "skip":
                    h.update(skipped=1, executed=0, skippedTests=h["selectedTests"], completedTests=[])
                if change == "missing":
                    h.update(selectedTests=["FixtureTests.Other/testB"], completedTests=["FixtureTests.Other/testB"])
                if change == "command":
                    d["attempts"][0]["argv"].remove("--parallel")
                if change == "failure":
                    d.update(authorized=False)
            self.repo.edit("target", fault)
            self.approve(head)
            self.assertNotEqual((self.preview(head) or {}).get("kind"), "reviewed-repair", change)
            self.repo.edit("target", lambda d: d.update(valid))

    def test_hook_and_packager_agree_and_retain_review_only_for_preview(self):
        head = self.repo.commit("driver", {self.ui: "new\n"})
        review = self.approve(head, "LungfishXCUITests")
        cli = subprocess.run([sys.executable, str(ROOT / "scripts/release/gate_evidence.py"), "unit-evidence",
                              "--root", str(self.repo.root), "--wait", "--commit", head], capture_output=True, text=True)
        self.assertEqual(cli.returncode, 0, cli.stdout + cli.stderr)
        self.assertIn("reviewed-repair", cli.stdout)
        ops = release.LocalReleaseOperations.__new__(release.LocalReleaseOperations)
        ops.root = self.repo.root
        ops.contract = SimpleNamespace(gates=SimpleNamespace(releaseNeutralPaths=NEUTRAL))
        source = {"commit": head, "clean": True}
        self.assertIsNone(ops._reviewed_repair("stable", source))
        self.assertIsNone(ops._reviewed_repair("preview", dict(source, clean=False)))
        record = ops._reviewed_repair("preview", source)
        ops._retain_repair(self.repo.logs, record)
        self.assertEqual((self.repo.logs / "unit-repair-review.md").read_bytes(), review.read_bytes())
        review.write_text("altered")
        with self.assertRaises(release.ReleaseError):
            ops._retain_repair(self.repo.logs, record)

    def test_preflight_checks_the_actual_dependency_heading_and_affected_classes(self):
        manifest = "Sources/LungfishWorkflow/Resources/ManagedTools/third-party-tools-lock.json"
        notes = "docs/release-notes/2099.1.1.md"
        fields = "Channel: Preview\nPrevious versioned release: v2099.1.0\nStable baseline: v2098.12.1\nDependency set: x\n"
        self.repo.commit("missing heading", {manifest: '{"dependencySet":"x"}', notes: fields,
                         "Tests/FixtureTests/ExampleTests.swift": "class ExampleTests {}\nextension ExampleReplayTests {}"})
        with self.assertRaisesRegex(release.ReleaseError, "Dependency versions"):
            release.LocalReleaseOperations.validate_notes(self.repo.root, "preview")
        self.repo.commit("heading", {notes: fields + "## Dependency versions\n"})
        with mock.patch.object(preview_checks, "ROOT", self.repo.root), \
                mock.patch.object(preview_checks, "account_slot") as slot:
            self.assertEqual(preview_checks.affected_replays(self.repo.root, self.base, ["OtherReplayTests"]),
                             ["ExampleReplayTests", "OtherReplayTests"])
            with mock.patch.object(preview_checks.subprocess, "run", return_value=SimpleNamespace(returncode=3)) as run:
                self.assertEqual(preview_checks.main(["preflight", "--replay", "ExampleReplayTests"]), 3)
                self.assertIn("ExampleReplayTests", run.call_args.args[0][3])
                slot.assert_called_once()
        with self.assertRaises(ValueError):
            preview_checks.affected_replays(self.repo.root, None, ["*"])

    def test_account_slot_releases_after_failure(self):
        import fcntl
        directory = self.repo.root / ".build/queue"
        with self.assertRaisesRegex(RuntimeError, "test stopped"):
            with preview_checks.account_slot("smoke", directory):
                with (directory / "verification.lock").open() as other:
                    with self.assertRaises(BlockingIOError):
                        fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)
                raise RuntimeError("test stopped")
        with preview_checks.account_slot("unit", directory):
            self.assertIn("unit", (directory / "verification.lock").read_text())


    def test_mixed_replay_and_unexecuted_suite_are_ineligible(self):
        for declaration in ("extension OtherReplayTests {}", "final class MissingTests: XCTestCase {}"):
            with self.subTest(declaration=declaration):
                self.repo.git("checkout", "-q", "--detach", self.base)
                head = self.repo.commit("mixed", {self.folder: "class SampleTests {}\n" + declaration})
                self.rerun(head, "target-" + head)
                self.approve(head)
                self.assertIsNone(gate._repair_scope(self.repo.root, self.base, head, NEUTRAL))

    def test_replaced_evidence_needs_new_review_and_added_cases_require_a_full_run(self):
        head = self.repo.commit("repair", {self.folder: "class SampleTests { }\n"})
        self.rerun(head)
        self.approve(head)
        self.assertIsNotNone(self.preview(head))
        self.repo.edit("target", lambda d: d.update(endedAt="2026-09-05T00:00:04+00:00"))
        self.assertIsNone(self.preview(head))
        self.approve(head)
        self.assertIsNotNone(self.preview(head))
        def add_case(d):
            h = d["attempts"][0]["harnesses"]["xctest"]
            h.update(selected=2, executed=2)
            for key in ("selectedTests", "completedTests"):
                h[key].append("FixtureTests.SampleTests/testB")
        self.repo.edit("target", add_case)
        self.approve(head)
        self.assertIsNone(self.preview(head))

    def test_early_replay_requires_each_class_to_execute(self):
        with self.assertRaisesRegex(ValueError, "MissingReplayTests"):
            preview_checks.check_replays({"attempts": [{"role": "authoritative", "harnesses": {"xctest": {
                "completedTests": ["Target.OKReplayTests/testA", "Target.MissingReplayTests/testB"],
                "skippedTests": ["Target.MissingReplayTests/testB"]}}}]}, ["OKReplayTests", "MissingReplayTests"])
