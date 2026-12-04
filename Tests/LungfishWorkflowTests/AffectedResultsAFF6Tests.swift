// AffectedResultsAFF6Tests.swift - The affected rows of the primer and Viral Recon line-ending faults
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
@testable import LungfishWorkflow

/// Lane AFF6 (`docs/contracts/SCOPE-AND-DELIVERY.md`, Affected results), reviews CRLF2 (Affected rows A and C) and PIV.
/// Row A, PRIMER-IMPORT-CRLF-COUNT: a primer scheme import up to 15288 counted a BED file with CRLF or lone CR line ends as
/// one line. The Inspector names its kind on a primer scheme bundle whose recount differs from its manifest
/// (`ProvenanceInspectorPrimerSchemeAffectedTests`). Row C, VIRALRECON-PRIMER-BED-CR: a Viral Recon run up to 15288 staged
/// a scheme's BED file with its carriage returns, so iVar or the primer FASTA could hold only the first primer. Its kind is
/// a narrower ``AffectedResultKind/viralRecon``, so the older Viral Recon rows stay as they are.
///
/// The new kinds are read by raw value, so the tests build where they do not exist yet.
final class AffectedResultsAFF6Tests: XCTestCase {
    private let importRowID = "PRIMER-IMPORT-CRLF-COUNT"
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aff6-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private func kind(_ raw: String) throws -> AffectedResultKind {
        try XCTUnwrap(AffectedResultKind(rawValue: raw), "the kind \(raw)")
    }

    func testTheImportRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == importRowID }, importRowID)
        XCTAssertEqual(row.kinds, [try kind("primerSchemeImportCounts")])
        XCTAssertEqual(row.firstBuild, 1806, "the first build that recorded a primer scheme import's counts")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks cad917aac")
        XCTAssertEqual(row.fixCommit, "cad917aac", "lane CRLF2's fix")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["cad917aac"], 17142)
        XCTAssertEqual(row.sentence, "The version that imported this primer scheme read its BED file, saved on Windows or with old "
            + "Mac line ends, as one line, so the primer and amplicon counts shown here are too low.")
        XCTAssertEqual(row.whatToDo, "The scheme's BED file is complete, so import it again with this version, which counts "
            + "every primer.")
    }
}
