"""PRIMER-OUT-OF-BAND-LINE-UNCAPPED: the words of the primer adapters' out-of-band warning.

The warning named every amplicon outside the range, so a range wrong for a whole alignment gave a line of kilobytes in
the card and the CLI, and it offered no wider range.
"""

import sys
import unittest
from pathlib import Path

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Sources/LungfishWorkflow/Resources/PrimerDesignAdapters/v1"))

import common as adapter_common  # noqa: E402


class OutOfBandLineCapTests(unittest.TestCase):
    def test_a_range_wrong_for_every_amplicon_names_five_counts_the_rest_and_offers_a_wider_range(self):
        amplicons = [(f"varVAMP_{index}", 300 + index) for index in range(40)]
        warnings = adapter_common.span_bound_warnings(amplicons, minimum=360, maximum=440, engine="varVAMP")
        self.assertEqual(warnings, [
            "40 of 40 amplicons are outside the requested size range of 360 to 440 bp. "
            "varVAMP_0 is 300 bp. varVAMP_1 is 301 bp. varVAMP_2 is 302 bp. varVAMP_3 is 303 bp. "
            "varVAMP_4 is 304 bp. 35 more are outside the range too. "
            "varVAMP wrote them, so the scheme keeps them. "
            "Check their lengths against your protocol before you order primers, "
            "or widen the range and design the scheme again."
        ])

    def test_the_line_stays_short_for_thousands_of_amplicons(self):
        amplicons = [(f"amplicon_with_a_long_name_{index}", 100) for index in range(5_000)]
        warnings = adapter_common.span_bound_warnings(amplicons, minimum=360, maximum=440, engine="Olivar")
        self.assertEqual(len(warnings), 1)
        self.assertLess(len(warnings[0]), 600)
        self.assertIn("4995 more are outside the range too.", warnings[0])

    def test_five_outside_are_all_named_in_the_words_they_had(self):
        amplicons = [(f"amp_{index}", 350) for index in range(5)] + [("amp_in", 400)]
        warnings = adapter_common.span_bound_warnings(amplicons, minimum=360, maximum=440, engine="Olivar")
        self.assertEqual(warnings, [
            "5 of 6 amplicons are outside the requested size range of 360 to 440 bp. "
            "amp_0 is 350 bp. amp_1 is 350 bp. amp_2 is 350 bp. amp_3 is 350 bp. amp_4 is 350 bp. "
            "Olivar wrote them, so the scheme keeps them. "
            "Check their lengths against your protocol before you order primers."
        ])

    def test_one_more_outside_reads_is_not_are(self):
        amplicons = [(f"amp_{index}", 350) for index in range(6)] + [("amp_in", 400)]
        warnings = adapter_common.span_bound_warnings(amplicons, minimum=360, maximum=440, engine="Olivar")
        self.assertEqual(len(warnings), 1)
        self.assertIn("amp_4 is 350 bp. 1 more is outside the range too. Olivar wrote them", warnings[0])
        self.assertNotIn("1 more are", warnings[0])


if __name__ == "__main__":
    unittest.main()
