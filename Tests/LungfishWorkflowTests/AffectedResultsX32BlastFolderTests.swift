// AffectedResultsX32BlastFolderTests.swift - A result with no saved BLAST search shows no BLAST badge row
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane X3-2C, AFFECTED-BLAST-ROW-NEVER-RAN (ruling X3-2-decide Q3). The five BLAST badge rows speak of a Verify with
/// BLAST… badge that an earlier version saved on the result. A verdict is saved in a `blast-verifications` folder, in the
/// result's folder or in its project's, so a result with neither folder holds no badge and shows none of the five rows.
/// The rule reads no verdict (BIO-BLAST ruling D), and either folder, even empty, keeps every row.
final class AffectedResultsX32BlastFolderTests: XCTestCase {
    private static let badgeRowIDs: Set<String> = [
        "BLAST-ESVIRITU-SPECIES", "BLAST-MATES", "BLAST-TIED-BEYOND-FIVE", "BLAST-ESVIRITU-FIRST-WORD", "BLAST-NAME-PHRASE-LEAK",
    ]
    private var root: URL!
    private var project: URL!
    private var result: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("x32c-\(UUID().uuidString)", isDirectory: true)
        project = root.appendingPathComponent("P.lungfish", isDirectory: true)
        result = project.appendingPathComponent("Analyses/taxtriage-2026-10-29", isDirectory: true)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A TaxTriage record of Stable 2026.10.29 (12045), a build that holds BLAST-ESVIRITU-FIRST-WORD (511 to 13672).
    private var record: ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.10.29 (12045)")
        return envelope
    }

    private func shown(in folder: URL) -> [String] {
        AffectedResults.rows(for: record, kind: .taxTriage, recordFolder: folder).map(\.backlogID)
    }

    private func makeVerificationsFolder(in folder: URL) throws {
        let verifications = folder.appendingPathComponent(BlastVerificationArchive.directoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: verifications, withIntermediateDirectories: true)
    }

    func testAResultInAProjectWithNoSavedSearchShowsNoBlastRow() throws {
        let found = try XCTUnwrap(BlastVerificationArchive.savedSearchProject(ofResult: result), "the result is in P.lungfish")
        XCTAssertEqual(found.lastPathComponent, "P.lungfish")
        let rows = shown(in: result)
        XCTAssertFalse(rows.contains("BLAST-ESVIRITU-FIRST-WORD"), "\(rows)")
        XCTAssertTrue(Self.badgeRowIDs.isDisjoint(with: rows), "\(rows)")
        XCTAssertTrue(rows.contains("TTREADS"), "a row of another fault stays")
    }

    func testABlastFolderInTheResultKeepsTheRow() throws {
        try makeVerificationsFolder(in: result)
        XCTAssertTrue(shown(in: result).contains("BLAST-ESVIRITU-FIRST-WORD"))
    }

    func testABlastFolderInTheProjectKeepsTheRow() throws {
        try makeVerificationsFolder(in: project)
        XCTAssertTrue(shown(in: result).contains("BLAST-ESVIRITU-FIRST-WORD"))
    }

    func testABlastFolderInASampleFolderOfABatchKeepsTheRow() throws {
        try makeVerificationsFolder(in: result.appendingPathComponent("S1", isDirectory: true))
        XCTAssertTrue(shown(in: result).contains("BLAST-ESVIRITU-FIRST-WORD"), "a batch keeps each sample's verdicts in its folder")
    }

    func testTheCallWithNoFolderKeepsTheRow() {
        XCTAssertTrue(AffectedResults.rows(for: record, kind: .taxTriage).map(\.backlogID).contains("BLAST-ESVIRITU-FIRST-WORD"))
    }
}
