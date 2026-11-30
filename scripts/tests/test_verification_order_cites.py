#!/usr/bin/env python3
"""docs/contracts/VERIFICATION-ORDER.md cites the rule it applies by the name of its row (VERIFICATION-ORDER-STALE-SOA-LINE).

A line number moves whenever SCOPE-AND-DELIVERY.md gains or loses a line, and the Publish row of VERIFICATION-ORDER.md
cited line 29, which is blank. The row it means, "Known issues reach the Stable page", is a table row that both files
can name."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ROW = "Known issues reach the Stable page"


class VerificationOrderCitationTests(unittest.TestCase):
    def test_the_known_issue_rule_is_cited_by_its_row_name_and_not_by_a_line_number(self):
        scope = (ROOT / "docs/contracts/SCOPE-AND-DELIVERY.md").read_text()
        order = (ROOT / "docs/contracts/VERIFICATION-ORDER.md").read_text()
        self.assertTrue(("| " + ROW + " |") in scope, "SCOPE-AND-DELIVERY.md holds the row")
        self.assertTrue(('"' + ROW + '"') in order, "VERIFICATION-ORDER.md names the row that it applies")
        self.assertIsNone(re.search(r"SCOPE-AND-DELIVERY\.md:\d+", order), "A line number moves with every line above it")


if __name__ == "__main__":
    unittest.main()
