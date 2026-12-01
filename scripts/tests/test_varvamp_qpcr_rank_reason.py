"""QPCR-RANK-FLAG-NOT-SHOWN: a qPCR assay that ranks first over an assay with a lower penalty says why.

varVAMP's own order puts the lowest penalty first. LGE ranks every assay with an off-target amplicon below the clean
ones (QPCR-SCREEN-DOES-NOT-STEER), so a clean assay with a higher penalty can rank first. Nothing saved or shown said
so, and the viewer and the CSV show no penalty.
"""

import sys
import tempfile
import unittest
import uuid
from pathlib import Path

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Sources/LungfishWorkflow/Resources/PrimerDesignAdapters/v1"))

from varvamp_adapter import normalize_varvamp_outputs  # noqa: E402

INPUT_ID = "00000000-0000-0000-0000-000000000001"
OLIGO = "ACGTACGTACGTACGTACGT"


def normalize(assays):
    """Normalize a qPCR folder of (name, off_target_amplicons, penalty) and return (target, warnings)."""
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        (root / "ambiguous_consensus.fasta").write_text(">vv_ambiguous_consensus\n" + "ACGT" * 150 + "\n", encoding="utf-8")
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


if __name__ == "__main__":
    unittest.main()
