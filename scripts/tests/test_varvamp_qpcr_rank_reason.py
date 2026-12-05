"""QPCR-RANK-FLAG-NOT-SHOWN: a qPCR assay that ranks first over an assay with a lower penalty says why.

varVAMP's own order puts the lowest penalty first. LGE ranks every assay with an off-target amplicon below the clean
ones (QPCR-SCREEN-DOES-NOT-STEER), so a clean assay with a higher penalty can rank first. Nothing saved or shown said
so, and the viewer and the CSV show no penalty.
"""

import sys
import tempfile
import types
import unittest
import uuid
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Sources/LungfishWorkflow/Resources/PrimerDesignAdapters/v1"))

from common import validate_request  # noqa: E402
from varvamp_adapter import normalize_varvamp_outputs, run_varvamp  # noqa: E402

INPUT_ID = "00000000-0000-0000-0000-000000000001"
OLIGO = "ACGTACGTACGTACGTACGT"


CONSENSUS = "ACGT" * 150
RANK_SENTENCE = (
    "varVAMP_1 is ranked first although varVAMP_0 has a lower penalty (1 against 2), "
    "because varVAMP_0 is flagged with an off-target amplicon. "
    "LGE ranks flagged assays below clean ones and orders each group by penalty."
)


def write_qpcr_folder(root, assays):
    """Write varVAMP's qPCR output folder for (name, off_target_amplicons, penalty) assays."""
    (root / "ambiguous_consensus.fasta").write_text(">vv_ambiguous_consensus\n" + CONSENSUS + "\n", encoding="utf-8")
    amplicons, primers, primer_rows, design_rows = [], [], [], []
    for index, (name, flag, penalty) in enumerate(assays):
        base = index * 100
        amplicons.append(f"vv_ambiguous_consensus\t{base + 10}\t{base + 100}\t{name}\t{index + 1}\t.\n")
        for suffix, strand, start in (("LEFT", "+", base + 10), ("PROBE", "-", base + 40), ("RIGHT", "-", base + 80)):
            primers.append(f"vv_ambiguous_consensus\t{start}\t{start + 20}\t{name}_{suffix}\t{index + 1}\t{strand}\t{OLIGO}\n")
            primer_rows.append(f"{name}\t{suffix}\t{start + 1}\t{start + 20}\t{OLIGO}\t20\t50\t60\t50\t60\t{penalty}\t{flag}\n")
        design_rows.append(f"{name}\t{flag}\t{penalty}\t-1.0\t90\t{base + 11}\t{base + 100}\t{OLIGO}\n")
    (root / "amplicons.bed").write_text("".join(amplicons), encoding="utf-8")
    (root / "primers.bed").write_text("".join(primers), encoding="utf-8")
    (root / "qpcr_primers.tsv").write_text(
        "qpcr_scheme\toligo_type\tstart\tstop\tseq\tsize\tgc_best\ttemp_best\tmean_gc\tmean_temp\tpenalty\t"
        "off_target_amplicons\n" + "".join(primer_rows), encoding="utf-8")
    (root / "qpcr_design.tsv").write_text(
        "qpcr_scheme\toff_target_amplicons\tpenalty\tdeltaG\tlength\tstart\tstop\tseq\n" + "".join(design_rows),
        encoding="utf-8")


def normalize(assays):
    """Normalize a qPCR folder of (name, off_target_amplicons, penalty) and return (target, warnings)."""
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        write_qpcr_folder(root, assays)
        return normalize_varvamp_outputs(
            root, mode="qpcr", source_input_id=INPUT_ID, target_id=str(uuid.uuid4()),
            label="synthetic", reference_path="native/input/ambiguous_consensus.fasta", minimum=70, maximum=200)


class QpcrRankReasonTests(unittest.TestCase):
    def test_a_clean_assay_ranked_first_over_a_lower_penalty_flagged_one_says_why(self):
        _target, warnings = normalize([("varVAMP_0", "Yes", 1.0), ("varVAMP_1", "No", 2.0)])
        self.assertEqual(warnings, [
            "varVAMP_1 is ranked first although varVAMP_0 has a lower penalty (1 against 2), "
            "because varVAMP_0 is flagged with an off-target amplicon. "
            "LGE ranks flagged assays below clean ones and orders each group by penalty."
        ])

    def test_every_lower_penalty_flagged_assay_is_named(self):
        _target, warnings = normalize([
            ("varVAMP_0", "Yes", 1.0), ("varVAMP_1", "No", 5.0), ("varVAMP_2", "Yes", 0.5)])
        self.assertEqual(len(warnings), 1)
        self.assertIn("varVAMP_1 is ranked first although varVAMP_2 and varVAMP_0 have lower penalties (0.5 and 1 against 5)", warnings[0])

    def test_no_reason_when_the_first_assay_also_has_the_lowest_penalty(self):
        self.assertEqual(normalize([("varVAMP_0", "No", 1.0), ("varVAMP_1", "Yes", 2.0)])[1], [])
        self.assertEqual(normalize([("varVAMP_0", "No", 1.0), ("varVAMP_1", "No", 2.0)])[1], [])

    def test_no_reason_when_the_flagged_assay_has_a_higher_penalty(self):
        self.assertEqual(normalize([("varVAMP_0", "Yes", 3.0), ("varVAMP_1", "No", 2.0)])[1], [])


class QpcrRankReasonRecordTests(unittest.TestCase):
    """VARVAMP-LGE-RANK-NOTE-AS-TOOL-WARNING: the rank sentence is LGE's, not varVAMP's.

    The viewer and the CLI show each nativeWarnings line as "varVAMP warning: ", so a run records LGE's own lines under
    lgeNotes and keeps nativeWarnings for the lines varVAMP wrote to its log.
    """

    def test_a_qpcr_run_records_the_rank_sentence_under_lge_notes_not_native_warnings(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            input_path = root / "input.fasta"
            input_path.write_text(f">row0\n{CONSENSUS}\n>row1\n{CONSENSUS}\n", encoding="utf-8")
            request = validate_request({
                "schemaVersion": 1, "engine": "varvamp", "engineVersion": "1.3.2",
                "analysisID": str(uuid.uuid4()), "runID": str(uuid.uuid4()), "resultID": str(uuid.uuid4()),
                "mode": "qpcr", "grouping": "perInput",
                "inputs": [{"id": INPUT_ID, "label": "synthetic", "path": str(input_path)}],
                "outputDirectory": str(root / "output"),
                "options": {
                    "nominalAmpliconLength": 135, "minimumAmpliconLength": 70, "maximumAmpliconLength": 200,
                    "workers": 1, "cumulativeConsensusThreshold": 0.95,
                },
            })
            stage = root / "stage"
            stage.mkdir()
            alignment = types.SimpleNamespace(process_alignment=lambda aligned, threshold: (aligned, []))

            def main():
                native_dir = Path(sys.argv[-1])
                alignment.process_alignment("aligned", 0.95)
                native_dir.mkdir(parents=True)
                write_qpcr_folder(native_dir, [("varVAMP_0", "Yes", 1.0), ("varVAMP_1", "No", 2.0)])
                (native_dir / "varvamp_log.txt").write_text(
                    "WARNING: coverage < 70 %. Possible solutions:\n\t - lower threshold\n", encoding="utf-8")

            runtime = {
                "modules": {"command": types.SimpleNamespace(__file__=__file__, main=main), "alignment": alignment},
                "distribution": "test::varvamp=1.3.2=fake",
                "modulePath": __file__,
            }
            with mock.patch("varvamp_adapter.verify_runtime", return_value=runtime):
                results, _, _, _, resolution = run_varvamp(request, stage, {"nativeEvents": []})
        self.assertEqual([assay["rank"] for assay in results[0]["targets"][0]["assays"]], [1, 2])
        diagnostics = resolution["coverageDiagnostics"][INPUT_ID]
        self.assertEqual(diagnostics.get("lgeNotes"), [RANK_SENTENCE])
        self.assertEqual(diagnostics["nativeWarnings"], ["coverage < 70 %. Possible solutions: lower threshold"])


if __name__ == "__main__":
    unittest.main()
