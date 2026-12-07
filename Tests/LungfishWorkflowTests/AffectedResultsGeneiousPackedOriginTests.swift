// AffectedResultsGeneiousPackedOriginTests.swift - The affected row of packed Geneious imports that cut a feature at the last base
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane C-CLIP-AFF, review C-GENEIOUS-2 ruling Q6 (GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE). Before lane C-GENEIOUS an inline
/// sequence set was refused, so the bundles at risk come from a Geneious export saved in packed form: an import up to Preview
/// 2026.11.25 (18076) cut a feature that ran across the origin of a circular sequence at the sequence's last base and said
/// nothing. The fix is C-GENEIOUS-2's reader fix `af9e3c2f3` (build 18171), which lands with the lane's `84ab2e697`. The record
/// cannot show the topology or the feature, so the row is broad by kind (a decoded Geneious import, the kind of
/// GENEIOUS-XML-INTERVAL-PLUS-ONE) and its first sentence carries the condition.
final class AffectedResultsGeneiousPackedOriginTests: XCTestCase {
    private let rowID = "GENEIOUS-PACKED-CIRCULAR-ORIGIN-FEATURE"
    private let xmlID = "GENEIOUS-XML-INTERVAL-PLUS-ONE"
    private let nameSpaceID = "GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN"

    private func theRow() throws -> AffectedResultRow {
        try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, "the row of \(rowID)")
    }

    /// The record a Geneious import leaves at the root of a reference bundle, for the export's file `sourceRelativePath`.
    private func importRecord(
        _ appVersion: String = "Lungfish 2026.11.25 (18076)", sourceRelativePath: String? = "Packed.geneious"
    ) -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture(
            workflowName: "Geneious Import", toolName: "Geneious Import",
            argv: ["lungfish-cli", "import", "geneious", "/data/Export.geneious", "--project", "/Project"]
        )
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        var explicit: [String: ParameterValue] = ["source": .file(URL(fileURLWithPath: "/data/Export.geneious"))]
        if let sourceRelativePath { explicit["source_relative_path"] = .string(sourceRelativePath) }
        record.options = ProvenanceOptions(explicit: explicit)
        return record
    }

    /// The backlog ids of the rows a record shows, as the Inspector asks for the kind the record names.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try theRow()
        XCTAssertEqual(row.kinds, [.geneiousReferenceImport])
        XCTAssertNil(row.firstBuild, "no build is measured as the first to import a packed list's features, so it is unsettled")
        XCTAssertEqual(row.lastBuild, 18076, "Preview 2026.11.25 is the newest build without the fix")
        XCTAssertEqual(row.fixCommit, "af9e3c2f3", "lane C-GENEIOUS-2's reader fix, which lands with 84ab2e697")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["af9e3c2f3"], 18171, "git rev-list --count af9e3c2f3")
        XCTAssertTrue(row.sentence.hasPrefix(
            "A Geneious export saved in packed form and imported by an earlier version can be missing part of a feature that "
                + "runs across the origin of a circular sequence"
        ), "the first sentence carries the condition")
        XCTAssertEqual(
            row.sentence,
            "A Geneious export saved in packed form and imported by an earlier version can be missing part of a feature that "
                + "runs across the origin of a circular sequence, and that version cut the feature at the sequence's last base "
                + "and said nothing, so its bases after the origin are missing from the annotation track and from every "
                + "extraction of it."
        )
        XCTAssertEqual(
            row.whatToDo,
            "If a circular sequence in your export has such a feature, import the export again to get the bases back, and if "
                + "none has, nothing changed."
        )
    }

    /// A bundle a Geneious import decoded from a Geneious document names the kind of the row beside the rows of earlier fixes.
    func testADecodedGeneiousImportShowsTheRowAtPreview20261125AndBefore() {
        for path in ["Example.geneious", "Folder/Plasmids.GENEIOUS", "Export/document.xml"] {
            XCTAssertEqual(AffectedResults.kind(of: importRecord(sourceRelativePath: path)), .geneiousReferenceImport, path)
            XCTAssertEqual(shown(importRecord(sourceRelativePath: path)), [rowID], "Preview 2026.11.25, \(path)")
        }
        XCTAssertEqual(shown(importRecord("Lungfish 2026.11.23 (15288)")), [xmlID, rowID], "Preview 2026.11.23")
        XCTAssertEqual(shown(importRecord("Lungfish 2026.11.21 (15190)")), [nameSpaceID, xmlID, rowID], "Stable 2026.11.21")
        XCTAssertEqual(shown(importRecord("Lungfish 2026.8.1 (4192)")), [nameSpaceID, xmlID, rowID], "the oldest release a row names")
    }

    /// A record of another kind shows no row, and no kind but the Geneious import names it.
    func testARecordOfAnotherKindShowsNoRow() {
        XCTAssertNil(AffectedResults.kind(of: importRecord(sourceRelativePath: "refs/reference.fa")), "a standalone reference")
        XCTAssertNil(AffectedResults.kind(of: importRecord(sourceRelativePath: nil)), "the collection folder's record")
        XCTAssertEqual(shown(importRecord("Lungfish 2026.11.25 (dev)")), [], "a dev build")
        for kind in AffectedResultKind.allCases where kind != .geneiousReferenceImport {
            let ids = AffectedResults.rows(forAppVersion: "Lungfish 2026.11.25 (18076)", kind: kind).map(\.backlogID)
            XCTAssertFalse(ids.contains(rowID), "\(kind)")
        }
    }

    /// The row holds every build up to Preview 2026.11.25, and a candidate packaged before the fix, but not the fix.
    func testTheRowHoldsPreview20261125AndACandidateBeforeTheFixButNotTheFix() throws {
        let row = try theRow()
        XCTAssertTrue(row.holds(build: 18076))
        XCTAssertTrue(row.holds(build: 1695), "the first build that decoded a Geneious document")
        XCTAssertFalse(row.holds(build: 18077), "the first build after Preview 2026.11.25")
        XCTAssertTrue(row.mayHold(build: 18170), "a candidate before af9e3c2f3")
        XCTAssertFalse(row.mayHold(build: 18171), "af9e3c2f3")
    }
}
