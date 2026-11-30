"""VARVAMP-DIMER-WARNING-WORDS: the unresolved primer dimer warning says what it means and where the file sits.

The warning named unsolvable_primer_dimers.txt but not what the listed pairs mean for the pools or where the file is
in the saved scheme, so a bench scientist searched the bundle.
"""

import sys
import unittest
from pathlib import Path

sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Sources/LungfishWorkflow/Resources/PrimerDesignAdapters/v1"))

from varvamp_adapter import parse_native_warnings  # noqa: E402


class DimerWarningWordsTests(unittest.TestCase):
    def test_the_dimer_warning_says_what_it_means_and_where_the_file_sits(self):
        log = "Job:\t Trying to solve primer dimers. \nResult:\t 5/37 dimers could not be resolved\n"
        self.assertEqual(parse_native_warnings(log), [
            "5 of 37 primer dimers could not be resolved. "
            "The two primers of each listed pair may bind each other in their pool, "
            "which can lower the yield of their amplicons. "
            "varVAMP lists the pairs in unsolvable_primer_dimers.txt, "
            "in this input's folder under native/adapter-output/native in the saved scheme. "
            "Check those pairs before you order primers."
        ])


if __name__ == "__main__":
    unittest.main()
