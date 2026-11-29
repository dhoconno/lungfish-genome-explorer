// AffectedResultsDemuxCaseFoldTests.swift - The affected row of demux runs whose sample outputs shared one name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF of backlog zero (2026-11-29, `docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results). DEMUX-SHARED-NAME-CASE-FOLD
/// is S1 (PROBE-S row 3). From 4de448dfa (build 354), which first named each demux output after its barcode or sample, to
/// Preview 2026.11.23 (15288), two samples whose output names a Mac disk takes for one, such as S1 and s1, or a sample named
/// unassigned, shared one file, so one sample's reads were lost with exit 0. Lane F1 refuses such runs (22e0ba473). The record
/// of a run names its kit and no sample names, so every demultiplexing kind holds the row and its words start with "If".
/// The tests read the table by backlog id, so they build at the lane's base, where the row does not exist.
final class AffectedResultsDemuxCaseFoldTests: XCTestCase {
    private static let caseFoldID = "DEMUX-SHARED-NAME-CASE-FOLD"

    /// Every kind a demultiplexing run's record can name (`AffectedResults.kind(of:)`), the broad one and each narrower one.
    private let demultiplexKinds: [AffectedResultKind] = [
        .fastqDemultiplex, .fastqDemultiplexSaturatedKit, .fastqDemultiplexExactBareNames,
        .fastqDemultiplexDualSearchedAnywhere, .fastqDemultiplexDualOneEnd, .fastqDemultiplexDualFormSwap,
        .fastqDemultiplexSingleOffset, .fastqDemultiplexBuiltInDualOffset, .fastqDemultiplexSharedNameGzip,
    ]

    private func holds(_ build: Int, _ kind: AffectedResultKind) -> Bool {
        AffectedResults.rows(forBuilds: build...build, kind: kind).contains { $0.backlogID == Self.caseFoldID }
    }

    func testTheCaseFoldRowNamesItsKindsBuildsAndFix() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.caseFoldID })
        XCTAssertEqual(Set(row.kinds), Set(demultiplexKinds), "every demultiplexing kind, since the record names no sample")
        XCTAssertEqual(row.firstBuild, 354, "4de448dfa, the first cutadapt demultiplexing")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 is the newest build without the fix")
        XCTAssertEqual(row.fixCommit, "22e0ba473", "F1's last fix commit")
        XCTAssertTrue(row.sentence.hasPrefix("If two samples"), "the record cannot show which names clashed")
        XCTAssertTrue(row.sentence.contains("such as S1 and s1"))
        XCTAssertTrue(row.whatToDo.contains("Demultiplex Barcodes again with this version"))
    }

    func testEveryDemultiplexingKindHoldsTheRowUpToPreview20261123AndNoOtherKindDoes() {
        for kind in demultiplexKinds {
            XCTAssertTrue(holds(4192, kind), "2026.8.1, the oldest release a row names, \(kind)")
            XCTAssertTrue(holds(15288, kind), "Preview 2026.11.23, \(kind)")
            XCTAssertFalse(holds(15289, kind), "the first build after Preview 2026.11.23, \(kind)")
            XCTAssertFalse(holds(353, kind), "a build before 4de448dfa, \(kind)")
        }
        for kind in AffectedResultKind.allCases where !demultiplexKinds.contains(kind) {
            XCTAssertFalse(holds(15288, kind), "\(kind)")
        }
    }

    func testADemultiplexRecordOfPreview20261123ShowsTheRowAndADevBuildDoesNot() {
        func record(_ appVersion: String) -> ProvenanceEnvelope {
            var record = ProvenanceEnvelope.fixture(
                workflowName: AffectedResults.RecordName.fastqDemultiplex, toolName: "cutadapt",
                argv: ["lungfish-cli", "fastq", "demultiplex", "/data/reads.fastq.gz", "--kit", "/data/custom.csv"]
            )
            record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
            return record
        }
        func shown(_ envelope: ProvenanceEnvelope) -> [String] {
            guard let kind = AffectedResults.kind(of: envelope) else { return [] }
            return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
        }
        XCTAssertTrue(shown(record("Lungfish 2026.11.23 (15288)")).contains(Self.caseFoldID), "Preview 2026.11.23")
        XCTAssertTrue(shown(record("Lungfish 2026.11.21 (15190)")).contains(Self.caseFoldID), "Stable 2026.11.21")
        XCTAssertFalse(shown(record("Lungfish 2026.11.23 (dev)")).contains(Self.caseFoldID), "a dev build")
    }
}
