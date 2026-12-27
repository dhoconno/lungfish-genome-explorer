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

    def test_incident_delegation_and_release_gates_agree(self):
        contracts = ROOT / "docs/contracts"
        owner = (contracts / "OWNER-DIRECTIONS.md").read_text()
        scope = (contracts / "SCOPE-AND-DELIVERY.md").read_text()
        order = (contracts / "VERIFICATION-ORDER.md").read_text()
        agent = (ROOT / ".claude/agents/lge-release.md").read_text()
        self.assertEqual(owner.count("| O187 |"), 1)
        rule = next(line for line in scope.splitlines() if line.startswith("| " + ROW + " |"))
        for guide in (rule, order, agent):
            self.assertIn("O187", guide)
            self.assertIn("last Stable tag", guide)
            self.assertNotIn("built only on the owner's word", guide)
        self.assertIn("without waiting for the owner", rule)
        self.assertIn("S1 cannot wait", rule)
        self.assertIn("Specific owner decisions prevail", rule)
        self.assertIn("Promotion requires the owner's word", order)
        self.assertIn("Only promotions use this table", order)
        self.assertIn("Verify the patch independently with all gates", order)
        self.assertIn("Never post the same warning twice", agent)
        self.assertIn("EVIDENCE-READ: PASS", agent)
        for name in ("EXPERT-PANEL.md", "RUNNING-A-PHASE-SESSION.md"):
            self.assertIn("O187", (contracts / name).read_text())


if __name__ == "__main__":
    unittest.main()
