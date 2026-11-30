// ProvenanceInspectorTaxTriageStripOrderTests.swift - The strip of an old TaxTriage result leads with the control rows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// AFFECTED-STRIP-WORDS-AND-WIRING (BIO-a). A row that can make a negative control read clean undoes every call of the
// batch, so the strip leads with TAXTRIAGE-FAILED-CONTROL-READS-CLEAN (or TAXTRIAGE-CONTROL-PARTIAL-RESULT for Preview
// 2026.11.1), then TTREADS and IMPORT-TAXTRIAGE-BATCH-HIDDEN. BUILDDB-BAM-FIT follows, since it touches one sample's views
// and counts, then every other row in the order it is written. The Inspector case drives `load(item:)` with a record on
// disk, so the wiring from the lookup to the Warnings and the strip is held too.

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class ProvenanceInspectorTaxTriageStripOrderTests: XCTestCase {
    private let leading = [
        "TAXTRIAGE-FAILED-CONTROL-READS-CLEAN", "TTREADS", "IMPORT-TAXTRIAGE-BATCH-HIDDEN", "BUILDDB-BAM-FIT",
    ]

    func testAStable20261029RecordOnDiskListsTheFailedControlRowFirst() async throws {
        let folder = try makeTaxTriageResultFolder(record: "Lungfish 2026.10.29 (12045)", marks: nil)
        let loaded = try await loadTaxTriageResult(folder)
        XCTAssertEqual(Array(loaded.posted.prefix(4)), leading, "the strip is told the control rows first")
        XCTAssertEqual(loaded.warnings.first, try affectedWords(["TAXTRIAGE-FAILED-CONTROL-READS-CLEAN"]).first,
                       "the Warnings start with the same row")
        let rows = try loaded.posted.map { id in try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }) }
        let words = try XCTUnwrap(AffectedResultsStrip.words(for: rows))
        XCTAssertTrue(words.hasPrefix(rows[0].words), "the strip reads the control row in full")
        XCTAssertTrue(words.hasSuffix(" more notes are under Warnings on the Inspector's Provenance tab."), words)
    }

    func testAPreview20261101RecordListsThePartialControlRowFirstThenTheBAMFitRow() {
        let ids = AffectedResults.rows(forAppVersion: "Lungfish 2026.11.1 (12518)", kind: .taxTriage).map(\.backlogID)
        XCTAssertEqual(Array(ids.prefix(2)), ["TAXTRIAGE-CONTROL-PARTIAL-RESULT", "BUILDDB-BAM-FIT"], "\(ids)")
    }

    func testTheTableLeadsWithTheControlRowsAndKeepsEveryOtherRowInItsWrittenOrder() {
        let ids = AffectedResults.rows.map(\.backlogID)
        XCTAssertEqual(Array(ids.prefix(5)), [
            "TAXTRIAGE-FAILED-CONTROL-READS-CLEAN", "TAXTRIAGE-CONTROL-PARTIAL-RESULT", "TTREADS",
            "IMPORT-TAXTRIAGE-BATCH-HIDDEN", "BUILDDB-BAM-FIT",
        ])
        XCTAssertEqual(ids[5], "EXTRACT-SCAN-EXTENDED-ID", "the next written row follows")
        XCTAssertEqual(Set(ids).count, ids.count, "no row is listed twice")
    }
}
