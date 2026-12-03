// ProvenanceInspectorExecutorRecountTests.swift - A right recount of a Run TaxTriage result drops the TT-STRAIN-GROUP row
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// AFFECTED-EXECUTOR-RECOUNT-KEEPS-ROW (lane X5-3, `SCR reviews/AFFECTED-m1-BIO-UX.md` backlog 3). The recount that the app
// runs on a stale database never rewrites the record of a result that Run TaxTriage made, so the record still names the
// build that ran the analysis, and the table holds kinds and builds only. A database whose `read_count` mark names
// `strain_groups` was counted by a build with the TT-STRAIN-GROUP fix (`TaxTriageDatabase+ReadCount.swift:16`), so the
// row goes, as BUILDDB-BAM-FIT and TTREADS go on their marks (`AffectedResults+S1Sweep.swift:358-364`).

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class ProvenanceInspectorExecutorRecountTests: XCTestCase {
    private let stable = "Lungfish 2026.10.29 (12045)"
    private let strainGroup = "TT-STRAIN-GROUP"

    func testARunTaxTriageResultCountedAgainByAFixedBuildDropsTheStrainGroupRow() async throws {
        let folder = try makeTaxTriageResultFolder(record: stable, marks: [
            TaxTriageDatabase.readCountMetadataKey: TaxTriageDatabase.currentReadCount,
        ])
        let loaded = try await loadTaxTriageResult(folder)
        XCTAssertFalse(loaded.posted.contains(strainGroup), "the mark shows a build with the fix counted it: \(loaded.posted)")
        XCTAssertFalse(loaded.warnings.contains(try affectedWords([strainGroup])[0]), "the Warnings drop it too")
        XCTAssertTrue(loaded.posted.contains("BUILDDB-BAM-FIT"), "a database with no fit mark keeps the fit row")
    }

    func testAnOlderMarkNoMarkOrASampleNotCountedAgainKeepsTheStrainGroupRow() async throws {
        let cases: [[String: String]] = [
            [TaxTriageDatabase.readCountMetadataKey: "odr_reads_aligned"],
            [TaxTriageDatabase.readCountMetadataKey: "odr_reads_aligned+organism_references"],
            [:],
            [TaxTriageDatabase.readCountMetadataKey: TaxTriageDatabase.currentReadCount, "not_recounted_samples": "[\"S2\"]"],
        ]
        for marks in cases {
            let folder = try makeTaxTriageResultFolder(record: stable, marks: marks)
            let posted = try await loadTaxTriageResult(folder).posted
            XCTAssertTrue(posted.contains(strainGroup), "\(marks)")
        }
    }

    /// X5-3 review SF1: a fixed build that counted every sample again drops the row, so its sentence no longer says that the note
    /// can stay after the result is counted again.
    func testTheStrainGroupWordsNoLongerSayARecountKeepsTheNote() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == strainGroup })
        XCTAssertFalse(row.sentence.contains("counted again"), row.sentence)
    }
}
