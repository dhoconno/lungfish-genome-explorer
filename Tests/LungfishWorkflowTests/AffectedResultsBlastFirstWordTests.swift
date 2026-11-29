// AffectedResultsBlastFirstWordTests.swift - The row of BLAST-ESVIRITU-FIRST-WORD (S1 sweep 2026-11-17, lane BLAST-FIRSTWORD)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

final class AffectedResultsBlastFirstWordTests: XCTestCase {
    private func ids(_ build: Int, _ kind: AffectedResultKind) -> [String] {
        AffectedResults.rows(forAppVersion: "Lungfish 2026.11.11 (\(build))", kind: kind).map(\.backlogID)
    }

    /// The kinds whose rows a BLAST check judged by organism names when a row had no tax ID: EsViritu, TaxTriage and
    /// NAO-MGS (BLAST-AFFECTED-ROW-ESVIRITU-ONLY, BIO-a).
    private let kinds: [AffectedResultKind] = [.esViritu, .taxTriage, .naoMgs]

    // BIO-THREE-ROWS item 4. A BLAST check judged by organism names took a best match that shared only the first word
    // of the row's name as supporting. The row holds a result from the first build that could BLAST-verify an EsViritu
    // row (4443f0068, 511, the consensus check), which is after the first-word rule (2164e5f21, 501), to Preview 2026.11.11
    // (13672). BIO-a widens it to TaxTriage and NAO-MGS, whose rows with no tax ID were judged the same way.
    func testTheFirstWordRowHoldsItsBuilds() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == "BLAST-ESVIRITU-FIRST-WORD" })
        XCTAssertEqual(row.kinds, kinds)
        XCTAssertEqual(row.firstBuild, 511, "4443f0068, the first BLAST check of an EsViritu row, after 2164e5f21 (501)")
        XCTAssertEqual(row.lastBuild, 13672, "Preview 2026.11.11, the newest build, lacks the fix")
        for kind in kinds {
            XCTAssertFalse(ids(510, kind).contains(row.backlogID), "\(kind)")
            XCTAssertTrue(ids(511, kind).contains(row.backlogID), "\(kind)")
            XCTAssertTrue(ids(12972, kind).contains(row.backlogID), "\(kind) Stable 2026.11.7")
            XCTAssertTrue(ids(13672, kind).contains(row.backlogID), "\(kind) Preview 2026.11.11")
            XCTAssertFalse(ids(13673, kind).contains(row.backlogID), "\(kind)")
        }
        for kind in AffectedResultKind.allCases where !kinds.contains(kind) {
            XCTAssertFalse(ids(13672, kind).contains(row.backlogID), "\(kind)")
        }
        XCTAssertEqual(
            row.sentence,
            "A BLAST check of a row with no tax ID, judged by organism names, could count a read as supporting "
                + "when its best match was another virus whose name starts with the same word."
        )
        XCTAssertEqual(row.fixCommit, "3c943cb8a", "the commit of the whole-word verdict fix, the last that changes a verdict")
        XCTAssertEqual(row.whatToDo, "Run Verify with BLAST… again.")
    }

    /// TaxTriage and NAO-MGS records of build 13000 show the row, those of Preview 2026.11.12 (13764) do not, and an
    /// EsViritu record shows it as before (BIO-a).
    func testTaxTriageAndNAOMGSRecordsOfAnAffectedBuildShowTheRow() {
        func shows(_ appVersion: String, _ kind: AffectedResultKind) -> Bool {
            var record = ProvenanceEnvelope.fixture()
            record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
            return AffectedResults.rows(for: record, kind: kind).contains { $0.backlogID == "BLAST-ESVIRITU-FIRST-WORD" }
        }
        for kind in kinds {
            XCTAssertTrue(shows("Lungfish 2026.11.8 (13000)", kind), "\(kind) 13000")
            XCTAssertFalse(shows("Lungfish 2026.11.12 (13764)", kind), "\(kind) 13764")
        }
        XCTAssertFalse(shows("Lungfish 2026.11.8 (13000)", .nvd), "the ruling widens the row to TaxTriage and NAO-MGS only")
    }
}
