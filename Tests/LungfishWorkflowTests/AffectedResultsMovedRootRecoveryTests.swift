// AffectedResultsMovedRootRecoveryTests.swift - The affected row of a virtual sample rebuilt from a moved source (F4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Bundle panel L8, F4 (L5 BIO item 5, ruled S1 latent in review L8 BIO ruling 3). From 7e7d1631b9 (409), a virtual
/// child whose recorded source no longer resolved was rebuilt from the first top-level bundle of the project that held a
/// file of the source's name, with no check of its reads, and that bundle was saved as the child's source. Two chunked ONT
/// runs both hold `chunks/run_0.fastq`, so a demultiplexed sample could be rebuilt empty or from another run's reads, for
/// good. L8's fix, 3f91ed5cb0 here and 6c1b1a378e on the lane's branch, takes a candidate only when it is the one such
/// bundle and holds the child's reads.
///
/// The row is read by its backlog id, so the tests build where the row does not exist yet. A demultiplexing run of an
/// affected build shows it whatever it searched, so its sentence carries the condition.
final class AffectedResultsMovedRootRecoveryTests: XCTestCase {
    private let rowID = "FASTQ-MOVED-ROOT-OTHER-SAMPLE"

    /// Every kind ``AffectedResults/kind(of:)`` gives a `lungfish fastq demultiplex` record.
    private let demultiplexKinds: [AffectedResultKind] = [
        .fastqDemultiplex, .fastqDemultiplexSaturatedKit, .fastqDemultiplexExactBareNames,
        .fastqDemultiplexDualSearchedAnywhere, .fastqDemultiplexDualOneEnd, .fastqDemultiplexDualFormSwap,
        .fastqDemultiplexSingleOffset, .fastqDemultiplexBuiltInDualOffset, .fastqDemultiplexSharedNameGzip,
    ]

    private func shownOnDemultiplex(_ app: String) -> [String] {
        var record = ProvenanceEnvelope.fixture(workflowName: AffectedResults.RecordName.fastqDemultiplex)
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        let kind = AffectedResults.kind(of: record) ?? .fastqDemultiplex
        return AffectedResults.rows(for: record, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesItsBuildsKindsAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.firstBuild, 409, "git rev-list --count 7e7d1631b9, which added the lookup by file name")
        XCTAssertEqual(
            row.lastBuild, 18532,
            "Preview 2026.12.2, the newest build the table holds, which also lacks the fix"
        )
        XCTAssertEqual(Set(row.kinds), Set(demultiplexKinds))
        XCTAssertEqual(
            row.sentence,
            "If the dataset this run demultiplexed was later renamed, moved or deleted, an earlier version could take a "
                + "sample's reads from another dataset's file of the same name, with no warning, so the sample and what "
                + "was made from it can hold no reads or another dataset's reads."
        )
        XCTAssertEqual(
            row.whatToDo,
            "If it was, run Demultiplex Barcodes again on the dataset in this version, then redo what was made from its "
                + "sample files, such as mappings, assemblies and counts."
        )
        // The landing measured both on the program branch: the lane's 6c1b1a378e is 3f91ed5cb0 there, and a cherry-pick
        // gives another hash and another count than the lane's branch did (18556).
        XCTAssertEqual(row.fixCommit, "3f91ed5cb")
        XCTAssertEqual(AffectedResults.fixCommitBuilds[row.fixCommit], 18591, "git rev-list --count 3f91ed5cb0")
    }

    func testADemultiplexRunOfAnAffectedBuildShowsTheRow() {
        for app in ["Lungfish 2026.12.2 (18532)", "Lungfish 2026.12.1 (18407)", "Lungfish 2026.11.27 (18228)",
                    "Lungfish 2026.10.29 (12045)", "Lungfish 2026.8.1 (4192)"] {
            XCTAssertTrue(shownOnDemultiplex(app).contains(rowID), app)
        }
    }

    func testEveryKindOfADemultiplexRunNamesTheRow() {
        for kind in demultiplexKinds {
            XCTAssertTrue(
                AffectedResults.rows(forBuilds: 18532...18532, kind: kind).map(\.backlogID).contains(rowID), "\(kind)"
            )
        }
    }

    /// A build after `lastBuild` holds the fix and shows no row, except a candidate packaged after Preview 2026.12.2 and
    /// before the fix commit, which lacks the fix too (``AffectedResults/fixCommitBuilds``).
    func testABuildAfterTheLastAffectedOneShowsNoRowExceptACandidateBeforeTheFix() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        let fix = try XCTUnwrap(AffectedResults.fixCommitBuilds[row.fixCommit], "the row's fix commit names its build")
        for kind in demultiplexKinds {
            XCTAssertFalse(
                AffectedResults.rows(forBuilds: 18533...18533, kind: kind).map(\.backlogID).contains(rowID), "\(kind)"
            )
        }
        XCTAssertFalse(row.holds(build: 18533), "the first build after Preview 2026.12.2")
        XCTAssertTrue(row.mayHold(build: 18560), "a candidate between Preview 2026.12.2 and the fix lacks the fix")
        XCTAssertTrue(row.mayHold(build: fix - 1), "the build before the fix")
        XCTAssertFalse(row.mayHold(build: fix), "the fix's own build holds the fix")
        XCTAssertFalse(row.mayHold(build: fix + 1), "a build after the fix")
    }

    /// The green pins: a record that names no build shows no row, and the row is no other kind's.
    func testARecordOfNoBuildOrOfAnotherKindShowsNoRow() {
        XCTAssertFalse(shownOnDemultiplex("Lungfish 2026.11.7 (dev)").contains(rowID))
        XCTAssertFalse(AffectedResults.rows(forBuilds: 18532...18532, kind: .fastqTrim).map(\.backlogID).contains(rowID))
    }
}
