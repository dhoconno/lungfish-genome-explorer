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

    /// X3-2C (ruling X3-2-decide item 3), a row of `lastBuild` 14072 and later. DERIVED-STATS-PRESTORAGE ends at Preview
    /// 2026.11.16 (14223), and its fix commit f61cae192 is build 14460, so candidate 14224 of 2026.11.17 lacks the fix, and the
    /// build of the fix and Preview 2026.11.17 (14707) hold it. The lane's last commit c9e13ce99 (14462) is a Fluidigm fix, so
    /// a candidate between the two holds the fix too (AFFECTED-FIXCOMMIT-IS-LANE-LAST).
    func testATrimRecordOfACandidateBuiltBeforeTheDerivedStatsFixShowsTheRow() {
        func shownOnTrim(_ app: String) -> [String] {
            var record = ProvenanceEnvelope.fixture(workflowName: "lungfish fastq trim")
            record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
            XCTAssertEqual(AffectedResults.kind(of: record), .fastqTrim, app)
            return AffectedResults.rows(for: record, kind: .fastqTrim).map(\.backlogID)
        }
        XCTAssertTrue(shownOnTrim("Lungfish 2026.11.17 (14224)").contains("DERIVED-STATS-PRESTORAGE"), "candidate 14224 lacks f61cae192")
        XCTAssertTrue(shownOnTrim("Lungfish 2026.11.17 (14459)").contains("DERIVED-STATS-PRESTORAGE"), "candidate 14459 lacks f61cae192")
        XCTAssertFalse(shownOnTrim("Lungfish 2026.11.17 (14460)").contains("DERIVED-STATS-PRESTORAGE"), "f61cae192 is build 14460")
        XCTAssertFalse(shownOnTrim("Lungfish 2026.11.17 (14461)").contains("DERIVED-STATS-PRESTORAGE"), "14461 holds f61cae192")
        XCTAssertEqual(shownOnTrim("Lungfish 2026.11.17 (14707)"), [], "Preview 2026.11.17")
    }

    /// Ruling X3-2-decide item 4. Every row's fix commit names its build, so the candidate rule reaches every row, and a lane
    /// that adds a row adds its entry. A fix commit the head does not hold has no build to measure yet and waits here with
    /// its reason. None waits now: X1-6's ac27aa9ca, which the ruling named, is on the head as f5a226bc0 (same patch id).
    private static let fixCommitsNotOnTheHead: [String: String] = [:]

    func testEveryRowsFixCommitNamesItsBuild() {
        XCTAssertFalse(AffectedResults.rows.isEmpty)
        for row in AffectedResults.rows where AffectedResults.fixCommitBuilds[row.fixCommit] == nil {
            XCTAssertNotNil(Self.fixCommitsNotOnTheHead[row.fixCommit], "\(row.backlogID) \(row.fixCommit) names no build")
        }
    }
}
