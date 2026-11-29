// BlastNamesSummaryWordsTests.swift - A BLAST row with no tax ID is not told that NCBI Taxonomy would judge it
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BLAST-NAMES-SUMMARY-WORDS (lane W1-3). The summary of a result that was not judged ended "NCBI Taxonomy is needed to
// judge them." for every such row. A row judged by names has no tax ID, so installing NCBI Taxonomy changes nothing, and
// the line under the summary says so. The install words stay for a row judged at its own tax ID.

import AppKit
import XCTest
@testable import LungfishCore
@testable import LungfishKit

@MainActor
final class BlastNamesSummaryWordsTests: XCTestCase {
    private func row(taxId: Int, judgedAt basis: BlastTaxonomyContext.Basis) -> BlastVerificationResult {
        var result = BlastVerificationResult(
            taxonName: "Hepatitis B virus", taxId: taxId,
            readResults: [BlastReadResult(
                id: "SRR1.1", verdict: .verified, topHitOrganism: "Woolly monkey hepatitis B virus", topHitAccession: "AF046996.1",
                percentIdentity: 100, eValue: 1e-30, matchesQueriedTaxon: true
            )],
            submittedAt: Date(), completedAt: Date(), rid: "R", blastProgram: "blastn", database: "core_nt"
        )
        result.judgedAt = basis
        return result
    }

    /// A summary of a names-only row has no install line, in the pane and in the Operations row's words.
    func testASummaryOfARowJudgedByNamesHasNoInstallLine() throws {
        let names = row(taxId: 0, judgedAt: .names)
        XCTAssertEqual(names.confidence, .notJudged)
        XCTAssertEqual(
            BlastResultsDrawerTab.notJudgedWords(of: names),
            "not judged, 1 of 1 reads with a significant hit."
        )
        XCTAssertEqual(
            BlastResultsDrawerTab.verificationSummary(for: names, subject: "S1"),
            "BLAST for Hepatitis B virus (sample S1): not judged, 1 of 1 reads with a significant hit."
        )

        let tab = BlastResultsDrawerTab(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        tab.showResults(names, recordURL: nil)
        tab.layoutSubtreeIfNeeded()
        XCTAssertFalse(tab.summaryLabel.stringValue.contains("NCBI Taxonomy"), tab.summaryLabel.stringValue)
        XCTAssertEqual(tab.judgedAtLabel.stringValue, BlastTaxonomyContext.Basis.names.judgedAtWords(taxId: 0))
    }

    /// A pin, green at the base. A row judged at its own tax ID still says NCBI Taxonomy is needed, since installing it helps.
    func testARowJudgedAtItsOwnTaxIdKeepsTheInstallLine() {
        XCTAssertEqual(
            BlastResultsDrawerTab.notJudgedWords(of: row(taxId: 10407, judgedAt: .rowTaxId)),
            "not judged, 1 of 1 reads with a significant hit. NCBI Taxonomy is needed to judge them."
        )
    }
}
