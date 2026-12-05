// AffectedResultsNaoMgsStreamTests.swift - The affected rows of the two NAO-MGS stream faults (lane AFF10)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF10 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results), ruling BIOQ Q2 and lane W3D-2. Up to Preview
/// 2026.11.24 (17377) the NAO-MGS import stream took the second mate of a pair wrong in two ways. Both fixes are on the head,
/// ca9caec1c (build 17664) and cf06a7016 (build 17666), so each row holds every build up to 17377 and none after. The tests
/// read the table by backlog id, so they compile at the base, where the rows do not exist yet.
final class AffectedResultsNaoMgsStreamTests: XCTestCase {
    private let duplicateID = "NAOMGS-STREAM-R2-NO-REV-START-DUPLICATE"

    /// The ids of the rows that a record made by `app` shows for `kind`.
    private func shown(_ app: String, kind: AffectedResultKind = .naoMgs) -> [String] {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    private func row(_ id: String) throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == id }, id)
    }

    // MARK: - NAOMGS-STREAM-R2-NO-REV-START-DUPLICATE (W3D-2, ca9caec1c)

    func testTheDuplicateRowNamesItsKindBuildsFixAndWords() throws {
        let duplicate = try row(duplicateID)
        XCTAssertEqual(duplicate.kinds, [.naoMgs])
        XCTAssertNil(duplicate.firstBuild, "the cause predates 2026-07-03, so no first build was measured")
        XCTAssertEqual(duplicate.lastBuild, 17377, "Preview 2026.11.24 lacks ca9caec1c")
        XCTAssertEqual(duplicate.fixCommit, "ca9caec1c")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["ca9caec1c"], 17664)
        XCTAssertEqual(duplicate.sentence, "The version that imported this result counted a second mate that the file gave no "
            + "position, as in a table with no prim_align_ref_start_rev column, so hits can read about double and PCR "
            + "duplicates high.")
        XCTAssertEqual(duplicate.whatToDo, "Import the original results file again, which makes a second result beside this "
            + "one, then remove this result.")
    }

    func testANaoMgsImportOfAnEarlierBuildShowsTheDuplicateRow() {
        for app in ["Lungfish 2026.11.24 (17377)", "Lungfish 2026.11.23 (15288)", "Lungfish 2026.10.28 (11807)"] {
            XCTAssertTrue(shown(app).contains(duplicateID), app)
        }
    }

    func testACleanResultShowsNoDuplicateRow() {
        // A NAO-MGS import of build 17664 or later, which a version newer than the last published release names.
        XCTAssertFalse(shown("Lungfish 2026.11.25 (17664)").contains(duplicateID))
        XCTAssertFalse(AffectedResults.rows(forBuilds: 17664...17664, kind: .naoMgs).map(\.backlogID).contains(duplicateID))
        // Another kind of the same build, and a build with no number.
        for kind in AffectedResultKind.allCases where kind != .naoMgs {
            XCTAssertFalse(shown("Lungfish 2026.11.24 (17377)", kind: kind).contains(duplicateID), "\(kind)")
        }
        XCTAssertFalse(shown("Lungfish 2026.11.24 (dev)").contains(duplicateID), "a build with no number")
    }

    func testACandidateBuiltBeforeTheDuplicateFixStillHoldsTheRow() throws {
        let duplicate = try row(duplicateID)
        XCTAssertTrue(duplicate.mayHold(build: 17377), "Preview 2026.11.24")
        XCTAssertTrue(duplicate.mayHold(build: 17500), "a candidate packaged after it and before ca9caec1c")
        XCTAssertTrue(duplicate.mayHold(build: 17663))
        XCTAssertFalse(duplicate.mayHold(build: 17664), "ca9caec1c is build 17664")
        XCTAssertFalse(duplicate.mayHold(build: 17976), "the head")
    }
}
