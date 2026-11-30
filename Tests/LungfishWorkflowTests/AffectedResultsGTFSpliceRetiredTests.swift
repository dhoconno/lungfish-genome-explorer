// AffectedResultsGTFSpliceRetiredTests.swift - No extraction record can tell a GTF track, so GTF-SPLICE is retired
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// AFFECTED-GTF-SPLICE-ROW-SHOWS-ON-NO-APP-BUNDLE (BIO-a). The old GTF fault touched a one-part extraction of a GTF
// transcript or CDS, but no field of an extraction record names the track or its source format
// (`SequenceExtractionPipeline.extractionExplicitOptions` and `extractionResolvedOptions`), and both bundle routes record
// no input file. The row keyed on joined exons with one part, which the app never writes for a one-part feature, and it
// showed on a CLI record of one region with `--concatenate-exons`, which the fault did not touch. BIO's rule then retires
// the row and its kind, and the release notes carry the fault.

import XCTest
@testable import LungfishWorkflow

final class AffectedResultsGTFSpliceRetiredTests: XCTestCase {
    func testACLIRecordOfOneRegionWithJoinedExonsShowsNoGTFSpliceRow() {
        var envelope = ProvenanceEnvelope.fixture(
            workflowName: "lungfish extract sequence",
            argv: ["lungfish-cli", "extract", "sequence", "--bundle", "source.lungfishref", "--region", "chr1:3-6",
                   "--concatenate-exons", "-o", "region.lungfishref"]
        )
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.16 (14223)")
        XCTAssertEqual(AffectedResults.kind(of: envelope), .sequenceExtractionBundle)
        let ids = AffectedResults.rows(for: envelope, kind: .sequenceExtractionBundle).map(\.backlogID)
        XCTAssertFalse(ids.contains("GTF-SPLICE"), "\(ids)")
        XCTAssertTrue(ids.contains("EXTRACT-SAME-SITE-DEDUP"), "the bundle's other rows stay")
    }

    func testTheTableHoldsNoGTFSpliceRow() {
        XCTAssertFalse(AffectedResults.rows.contains { $0.backlogID == "GTF-SPLICE" })
    }
}
