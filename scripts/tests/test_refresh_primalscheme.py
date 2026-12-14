"""Tests for scripts/primer-schemes/refresh-primalscheme.py (F10).

Run: /opt/homebrew/bin/python3 -m unittest scripts/tests/test_refresh_primalscheme.py
No network: the registry is a folder the test writes.
"""

from __future__ import annotations

import hashlib
import importlib.util
import json
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("refresh_primalscheme", ROOT / "scripts/primer-schemes/refresh-primalscheme.py")
refresh = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(refresh)

BED8 = (
    "# artic-bed-version v3.0\n"
    "MT903345\t52\t80\t2o0fvmwf_1_LEFT_1\t1\t+\tACGT\tpw=1.0\n"
    "MT903345\t2470\t2496\t359ba5b8_1_RIGHT_1\t1\t-\tACGT\tpw=1.0\n"
    "MT903345\t2300\t2326\t2o0fvmwf_2_LEFT_1\t2\t+\tACGT\t\n"
    "MT903345\t4700\t4726\t2o0fvmwf_2_RIGHT_1\t2\t-\tACGT\tpc=3\n"
)


class ReadBedTests(unittest.TestCase):
    def test_eight_columns_and_two_prefixes_pair_by_number(self):
        counts = refresh.read_bed(BED8, "mpox.bed")
        self.assertEqual(counts["primers"], 4)
        self.assertEqual(counts["amplicons"], 2)
        self.assertEqual(counts["contigs"], ["MT903345"])

    def test_probe_rows_are_skipped(self):
        counts = refresh.read_bed("r\t1\t5\tq_1_LEFT_1\t1\t+\nr\t9\t12\tq_1_PROBE_1\t1\t+\nr\t20\t25\tq_1_RIGHT_1\t1\t-\n", "q.bed")
        self.assertEqual((counts["primers"], counts["amplicons"]), (2, 1))

    def test_a_qiaseq_alternate_with_no_partner_joins_its_amplicon(self):
        counts = refresh.read_bed(
            "M\t3317\t3345\tQIAseq_24-2_LEFT\t2\t+\nM\t3367\t3397\tQIAseq_24_LEFT\t2\t+\nM\t3562\t3585\tQIAseq_24_RIGHT\t2\t-\n",
            "qiaseq.bed")
        self.assertEqual(counts["amplicons"], 1)

    def test_nine_columns_are_refused_with_the_readers_words(self):
        with self.assertRaises(refresh.RefreshError) as caught:
            refresh.read_bed("r\t1\t5\tq_1_LEFT_1\t1\t+\tA\tpw=1\textra\n", "lab.bed")
        self.assertEqual(str(caught.exception), "Line 1 of lab.bed has 9 columns. A primer BED line has 4 to 8.")

    def test_an_amplicon_with_no_right_primer_is_refused(self):
        with self.assertRaises(refresh.RefreshError):
            refresh.read_bed("r\t1\t5\tq_1_LEFT_1\t1\t+\n", "lab.bed")


class FileTests(unittest.TestCase):
    def test_zika_names_are_renamed_to_left_and_right(self):
        renamed = refresh.renamed_bed(b"KJ776791.2\t28\t52\t400_1_out_L\t0\t+\nKJ776791.2\t482\t504\t400_1_out_R\t0\t-\n",
                                      refresh.EXTRAS[1]["rename"])
        self.assertEqual(renamed, b"KJ776791.2\t28\t52\tZikaAsian_1_LEFT\t0\t+\nKJ776791.2\t482\t504\tZikaAsian_1_RIGHT\t0\t-\n")

    def test_only_the_records_the_bed_names_are_kept(self):
        fasta = b">A|x\nACGT\nAC\n>B|y\nGGGG\n"
        self.assertEqual(refresh.fasta_records(fasta, {"A|x"}), b">A|x\nACGT\nAC\n")
        self.assertEqual(refresh.read_fasta(fasta), [("A|x", 6), ("B|y", 4)])

    def test_licence_strings_become_spdx_ids(self):
        self.assertEqual(refresh.spdx("CC BY-SA 4.0"), "CC-BY-SA-4.0")
        self.assertEqual(refresh.spdx("CC-BY-4.0"), "CC-BY-4.0")
        with self.assertRaises(refresh.RefreshError):
            refresh.spdx("Proprietary")


class CatalogueTests(unittest.TestCase):
    def _catalogue(self, root: pathlib.Path, bed: bytes, fasta: bytes, md5: str | None = None) -> None:
        folder = root / "primerschemes/demo-virus/400/v1.0.0"
        folder.mkdir(parents=True)
        (folder / "primer.bed").write_bytes(bed)
        (folder / "reference.fasta").write_bytes(fasta)
        (folder / "info.json").write_text(json.dumps({"description": "A demo scheme"}))
        entry = {"status": "validated", "license": "CC BY-SA 4.0", "authors": ["demo lab"], "citations": [],
                 "species": [10244], "primer_bed_md5": md5 or hashlib.md5(bed).hexdigest(),
                 "reference_fasta_md5": hashlib.md5(fasta).hexdigest()}
        (root / "index.json").write_text(json.dumps({"primerschemes": {"demo-virus": {"400": {"v1.0.0": entry}}}}))

    def test_an_entry_is_copied_unchanged_with_its_attribution(self):
        with tempfile.TemporaryDirectory() as temp:
            root = pathlib.Path(temp)
            bed = BED8.encode()
            fasta = b">MT903345 mpox\nACGT\n"
            self._catalogue(root, bed, fasta)
            schemes, records = refresh.quick_lab_schemes(root, "c0ffee")
            self.assertEqual([scheme["name"] for scheme in schemes], ["demo-virus-400-v1.0.0"])
            scheme = schemes[0]
            self.assertEqual(scheme["payload"], {"primers.bed": bed, "reference.fasta": fasta})
            manifest = scheme["manifest"]
            self.assertEqual(manifest["organism"], "Monkeypox virus")
            self.assertEqual(manifest["catalogue"]["license"], "CC-BY-SA-4.0")
            self.assertEqual(manifest["catalogue"]["status"], "validated")
            self.assertEqual(manifest["catalogue"]["url"],
                             "https://github.com/quick-lab/primerschemes/tree/c0ffee/primerschemes/demo-virus/400/v1.0.0")
            self.assertEqual(manifest["reference_fasta"]["contigs"], [{"name": "MT903345", "length": 4}])
            self.assertNotIn("reference_accessions", manifest)
            out = root / "out"
            refresh.write_bundle(out, scheme, scheme["payload"])
            provenance = (out / "demo-virus-400-v1.0.0.lungfishprimers/PROVENANCE.md").read_text()
            self.assertIn("demo lab", provenance)
            self.assertIn("https://creativecommons.org/licenses/by-sa/4.0/", provenance)
            self.assertIn("no (renamed only)", provenance)

    def test_a_file_whose_md5_differs_is_refused_naming_it(self):
        with tempfile.TemporaryDirectory() as temp:
            root = pathlib.Path(temp)
            self._catalogue(root, BED8.encode(), b">MT903345\nACGT\n", md5="0" * 32)
            with self.assertRaises(refresh.RefreshError) as caught:
                refresh.quick_lab_schemes(root, "c0ffee")
            self.assertIn("demo-virus/400/v1.0.0/primer.bed", str(caught.exception))


class LockTests(unittest.TestCase):
    def test_the_diff_names_added_removed_status_and_file_changes(self):
        before = {"sources": {"quick-lab/primerschemes": {"commit": "a"}},
                  "bundles": {"x": {"origin": "q", "status": "draft", "files": {"primers.bed": "1"}},
                              "gone": {"origin": "q", "status": "tested", "files": {}}}}
        after = {"sources": {"quick-lab/primerschemes": {"commit": "b"}},
                 "bundles": {"x": {"origin": "q", "status": "validated", "files": {"primers.bed": "2"}},
                             "new": {"origin": "q", "id": "new/400/v1", "status": "draft", "files": {}}}}
        self.assertEqual(refresh.lock_diff(before, after), [
            "source quick-lab/primerschemes: a -> b",
            "added new (new/400/v1)",
            "removed gone",
            "status x: draft -> validated",
            "changed x: primers.bed",
        ])

    def test_the_shipped_bundles_match_the_committed_lock(self):
        self.assertEqual(refresh.check(refresh.DEFAULT_OUTPUT, refresh.DEFAULT_LOCK), [])


class NoticesTests(unittest.TestCase):
    def test_third_party_notices_name_every_scheme_with_its_licence_and_pinned_link(self):
        spec = importlib.util.spec_from_file_location("generate_notices", ROOT / "scripts/release/generate-notices.py")
        notices = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(notices)
        manifests = notices.load_primer_schemes()
        self.assertEqual(len(manifests), len(json.loads(refresh.DEFAULT_LOCK.read_text())["bundles"]))
        text = (ROOT / "THIRD-PARTY-NOTICES").read_text(encoding="utf-8")
        self.assertIn("Primer schemes (data files bundled with the app)", text)
        mpox = notices.render_primer_scheme_section(next(m for m in manifests if m["name"] == "artic-inrb-mpox-2500-v1.0.1"))
        self.assertIn("License: CC-BY-SA-4.0 (https://creativecommons.org/licenses/by-sa/4.0/)", mpox)
        self.assertIn(f"tree/{refresh.QUICK_LAB_COMMIT}/primerschemes/artic-inrb-mpox/2500/v1.0.1", mpox)
        self.assertIn("Files: unmodified", mpox)
        self.assertIn(mpox, text)
        qiaseq = notices.render_primer_scheme_section(next(m for m in manifests if m["name"] == "QIASeqDIRECT-SARS2"))
        self.assertIn("License: No licence published by QIAGEN.", qiaseq)


if __name__ == "__main__":
    unittest.main()
