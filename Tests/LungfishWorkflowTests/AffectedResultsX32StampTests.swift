// AffectedResultsX32StampTests.swift - A record stamped with a patch version and no build number (AFFECTED-STAMP-NO-BUILD-NUMBER)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane X3-2, AFFECTED-STAMP-NO-BUILD-NUMBER (tsv:100). Stable 2026.11.14 is build 13927, packaged from a patch branch of
/// Stable 2026.11.7 (12972), and no other build carries its version. A record that names `2026.11.14` with no build number
/// read as builds 13925 to 14071, which hold none of the rows of 2026.11.7, so it showed none of them.
final class AffectedResultsX32StampTests: XCTestCase {
    private func shown(_ app: String, kind: AffectedResultKind) -> [String] {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testARecordWithOnlyTheVersionOfTheStablePatchShowsWhatBuild13927Shows() {
        var rows = 0
        for kind in AffectedResultKind.allCases {
            let bare = shown("2026.11.14", kind: kind)
            XCTAssertEqual(bare, shown("Lungfish 2026.11.14 (13927)", kind: kind), "\(kind)")
            rows += bare.count
        }
        XCTAssertGreaterThan(rows, 5, "the rows of Stable 2026.11.7 that the patch holds the defect of")
    }

    func testTheVersionOfTheStablePatchNamesOnlyItsBuild() {
        XCTAssertEqual(AffectedResults.builds(ofVersion: "2026.11.14"), 13927...13927)
    }

    func testTheRowTheStablePatchCarriesIsStillLeftOutOfARecordWithOnlyItsVersion() {
        let gzip = AffectedResultKind.fastqDemultiplexSharedNameGzip
        XCTAssertFalse(shown("2026.11.14", kind: gzip).contains("DEMUX-SHARED-NAME-GZIP"), "bbfe6550d is in the patch")
        XCTAssertTrue(shown("2026.11.14", kind: .viralRecon).contains("VIRALRECON-READ-ORDER"), "not in the patch")
    }
}
