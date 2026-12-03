// AffectedResultsX32BuildGapsTests.swift - A candidate packaged before a fix still lacks it (AFFECTED-TABLE-BUILD-GAPS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane X3-2, AFFECTED-TABLE-BUILD-GAPS (md:43), the first gap. A row's `lastBuild` is the newest published build that lacks
/// the fix, so a candidate that was packaged after it, before the commit of the fix, and never published matched no row.
/// TTREADS ends at Stable 2026.10.29 (12045), its fix commit 25a9357f6 is build 12486, and Preview 2026.11.1 (12518) holds
/// it, so builds 12046 to 12485 lack the fix.
final class AffectedResultsX32BuildGapsTests: XCTestCase {
    private func shown(_ app: String, kind: AffectedResultKind) -> [String] {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testACandidateBuiltBeforeTheTTREADSFixShowsTheRow() {
        for build in [12046, 12100, 12485] {
            XCTAssertTrue(
                shown("Lungfish 2026.11.1 (\(build))", kind: .taxTriage).contains("TTREADS"), "candidate \(build) lacks 25a9357f6"
            )
        }
    }

    func testTheBuildOfTheFixAndThePublishedBuildsAroundItAreAsBefore() {
        XCTAssertFalse(shown("Lungfish 2026.11.1 (12486)", kind: .taxTriage).contains("TTREADS"), "25a9357f6 is build 12486")
        XCTAssertFalse(shown("Lungfish 2026.11.1 (12518)", kind: .taxTriage).contains("TTREADS"), "Preview 2026.11.1")
        XCTAssertTrue(shown("Lungfish 2026.10.29 (12045)", kind: .taxTriage).contains("TTREADS"), "Stable 2026.10.29")
    }

    func testTheSameHoldsForARowOfAnotherKindAndRelease() {
        // FASTQ-TRIM-READ-ORDER ends at Stable 2026.11.7 (12972), and its fix commit 1cf7f7b28 is build 13092.
        XCTAssertTrue(shown("Lungfish 2026.11.8 (13091)", kind: .fastqTrim).contains("FASTQ-TRIM-READ-ORDER"))
        XCTAssertFalse(shown("Lungfish 2026.11.8 (13092)", kind: .fastqTrim).contains("FASTQ-TRIM-READ-ORDER"))
        XCTAssertFalse(shown("Lungfish 2026.11.8 (13190)", kind: .fastqTrim).contains("FASTQ-TRIM-READ-ORDER"), "Preview 2026.11.8")
    }
}
