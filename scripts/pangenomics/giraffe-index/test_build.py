# SPDX-License-Identifier: MIT
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import build


FIXTURE = Path(__file__).resolve().parents[3] / "docs/user-manual/fixtures/pangenomes"
NATIVE_VG = os.environ.get("VG_TEST_BINARY")


class CacheTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.parent = Path(scratch.name) / "Project Δ.lungfish" / "Analyses"
        self.vg = Path(scratch.name) / "vg"
        self.vg.write_bytes(b"test tool")
        self.graph = Path(scratch.name) / "graph.gbz"
        self.graph.write_bytes(b"GBZ test graph")
        self.graph.with_suffix(".dist").write_bytes(b"unrelated")
        probe = patch("build.subprocess.check_output", return_value="v1.79.0\n")
        self.probe = probe.start()
        self.addCleanup(probe.stop)

    def run_build(self):
        return build.build(self.graph, self.vg, self.parent, "shortread", 2)

    def produce(self, argv, cwd, check):
        self.assertIn("--no-guessing", argv)
        self.assertEqual(argv[argv.index("-G") + 1], str(self.graph.resolve()))
        self.assertTrue(check)
        self.assertEqual(list(cwd.iterdir()), [])
        for name in ("graph.dist", "graph.shortread.withzip.min", "graph.shortread.zipcodes", "junk"):
            (cwd / name).write_bytes(name.encode())

    def test_manifest_and_existing_cache(self):
        with patch("build.subprocess.run", side_effect=self.produce) as runner:
            cache = self.run_build()
            with self.assertRaises(FileExistsError):
                self.run_build()
            runner.assert_called_once()
        graph_hash = hashlib.sha256(self.graph.read_bytes()).hexdigest()
        self.assertEqual(cache.name, f".vg-1.79.0-{graph_hash}-shortread")
        names = ("graph.dist", "graph.shortread.withzip.min", "graph.shortread.zipcodes")
        self.assertEqual({p.name for p in cache.iterdir()}, {*names, "index.json", "build.json"})
        self.assertEqual(json.loads((cache / "index.json").read_text()), {
            "graphSHA256": graph_hash, "vgVersion": "1.79.0", "presetGroup": "shortread",
            "files": {name: hashlib.sha256(name.encode()).hexdigest() for name in names},
        })
        receipt = json.loads((cache / "build.json").read_text())
        self.assertEqual(receipt["vgSHA256"], hashlib.sha256(self.vg.read_bytes()).hexdigest())
        self.assertEqual(receipt["argv"][1], runner.call_args.args[0])

    def test_reject_zero_negative_and_overflow_limit(self):
        for limit in (0, -1, 2147483648):
            with self.subTest(limit=limit), self.assertRaises(ValueError):
                build.build(self.graph, self.vg, self.parent, "shortread", 2, limit)
        self.probe.assert_not_called()
        self.assertFalse(self.parent.exists())

    def test_wrong_graph_digest_never_indexes(self):
        with patch("build.subprocess.run") as runner:
            for limit in (None, 500):
                with self.subTest(limit=limit), self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                    build.build(self.graph, self.vg, self.parent, "longread", 1, limit, "0" * 64)
            runner.assert_not_called()
        self.assertFalse(self.parent.exists())

    def test_explicit_minimizer_presets(self):
        for group, preset in (("shortread", ["-k", "29", "-w", "11"]),
                              ("longread", ["-k", "31", "-w", "50", "-W"])):
            index, minimizer = build.index_commands(self.vg, self.graph, group, 2, 500)
            self.assertEqual(index[1:], ["index", "-t", "2", "--snarl-limit", "500",
                                        "-j", "graph.dist", str(self.graph)])
            self.assertEqual(minimizer[1:], [
                "minimizer", "-t", "2", *preset, "-d", "graph.dist", "-o",
                f"graph.{group}.withzip.min", "-z", f"graph.{group}.zipcodes", str(self.graph),
            ])

    def test_reject_wrong_version_before_indexing(self):
        self.probe.return_value = "v1.79.0-99-gabcdef"
        with self.assertRaises(ValueError):
            self.run_build()
        self.assertFalse(self.parent.exists())

    def test_invalid_inputs_and_partial_results_never_publish(self):
        for problem in ("partial", "missing", "empty", "symlink", "graph", "tool"):
            def faulty(argv, cwd, check):
                self.produce(argv, cwd, check)
                path = cwd / "graph.shortread.zipcodes"
                path.unlink()
                if problem == "partial":
                    raise subprocess.CalledProcessError(1, argv)
                if problem == "empty":
                    path.touch()
                if problem == "symlink":
                    path.symlink_to(cwd / "graph.dist")
                if problem in ("graph", "tool"):
                    path.write_bytes(b"index")
                    source = self.graph if problem == "graph" else self.vg
                    source.write_bytes(source.read_bytes() + b"changed")

            with self.subTest(problem=problem), patch("build.subprocess.run", side_effect=faulty):
                with self.assertRaises((OSError, ValueError, subprocess.CalledProcessError)):
                    self.run_build()
                self.assertEqual(list(self.parent.iterdir()), [])


@unittest.skipUnless(NATIVE_VG, "Set VG_TEST_BINARY to run the real fixture")
class NativeTests(unittest.TestCase):
    def test_practice_graph(self):
        with tempfile.TemporaryDirectory() as tmp:
            vg = str(Path(NATIVE_VG).resolve())
            graph = FIXTURE / "Practice.gbz"
            sha = hashlib.sha256(graph.read_bytes()).hexdigest()
            for group, preset in (("shortread", "default"), ("longread", "hifi")):
                baseline = None
                for limit in (None, 1):
                    with self.subTest(group=group, limit=limit):
                        extra = [] if limit is None else ["--snarl-limit", str(limit)]
                        parent = Path(tmp) / str(limit) / "Project Δ.lungfish" / "Analyses"
                        subprocess.run([
                            sys.executable, str(Path(build.__file__).resolve()), "--gbz", str(graph),
                            "--vg", vg, "--output", str(parent), "--group", group, "--threads", "2",
                            "--expected-graph-sha256", sha, *extra,
                        ], check=True)
                        folder = parent / f".vg-1.79.0-{sha}-{group}"
                        receipt = json.loads((folder / "build.json").read_text())
                        self.assertEqual(receipt["snarlLimit"], limit)
                        cmds = [args[1] for args in receipt["argv"]]
                        expected = ["autoindex"] if limit is None else ["index", "minimizer"]
                        self.assertEqual(cmds, ["version", *expected])
                        index = folder / "index.json"
                        self.assertLessEqual(index.stat().st_size, 8192)
                        manifest = json.loads(index.read_text())
                        self.assertEqual(manifest["graphSHA256"], sha)
                        self.assertEqual(manifest["presetGroup"], group)
                        self.assertEqual(manifest["vgVersion"], "1.79.0")
                        names = ["graph.dist", f"graph.{group}.withzip.min", f"graph.{group}.zipcodes"]
                        self.assertEqual(set(manifest["files"]), set(names))
                        dist, minimizers, zipcodes = [str(folder / name) for name in names]
                        gaf = subprocess.check_output([
                            vg, "giraffe", "-t", "2", "-Z", str(graph), "-b", preset,
                            "-d", dist, "-m", minimizers, "-z", zipcodes,
                            "--index-basename", str(folder / "graph"), "-o", "gaf",
                            "-f", str(FIXTURE / "examples.fastq"),
                        ], text=True)
                        rows = [line.split("\t") for line in gaf.splitlines() if not line.startswith("@")]
                        paths = {row[0]: row[5] for row in rows}
                        self.assertNotEqual(paths["shared"], "*")
                        self.assertEqual(paths["nohit"], "*")
                        if baseline is None:
                            baseline = paths
                        else:
                            self.assertEqual(paths, baseline)
                        for name, expected in manifest["files"].items():
                            self.assertEqual(hashlib.sha256((folder / name).read_bytes()).hexdigest(), expected)


if __name__ == "__main__":
    unittest.main()
