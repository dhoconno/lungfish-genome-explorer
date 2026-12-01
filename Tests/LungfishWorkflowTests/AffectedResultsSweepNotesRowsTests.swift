// AffectedResultsSweepNotesRowsTests.swift - The Geneious and nf-core rows the 2026.11.22 notes owe
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// AFFECTED-SWEEP-2026-11-28-ROWS (lane X5-3). Preview 2026.11.22 (15276) fixed two faults whose results carried no
// Affected results row. GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN: from 60f757373 (1695) a Geneious import wrote a sequence
// name with a space whole into the GFF3 seqid, while the bundle named the sequence by the first word of its FASTA header,
// so no view showed its features, until 93666a80c (15198). NFCORE-STAGED-COPY-CASE-ONLY-CLASH: only an input whose path
// held a space was staged (`NFCoreLaunchStaging.swift:116-133`), so two inputs clashed only when both paths held one, as
// the notes say (`docs/release-notes/2026.11.22.md:40,77`). The tests read the table by backlog id.

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

final class AffectedResultsSweepNotesRowsTests: XCTestCase {
    private static let geneiousID = "GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN"
    private static let nfCoreID = "NFCORE-STAGED-COPY-CASE-ONLY-CLASH"

    /// The record a Geneious import leaves at the root of a reference bundle it decoded from `sourceRelativePath`.
    private func geneiousRecord(_ appVersion: String, sourceRelativePath: String = "Export/Plasmids.geneious") -> ProvenanceEnvelope {
        var record = ProvenanceEnvelope.fixture(
            workflowName: "Geneious Import", toolName: "Geneious Import",
            argv: ["lungfish-cli", "import", "geneious", "/data/Export.geneious", "--project", "/Project"]
        )
        record.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        record.options = ProvenanceOptions(explicit: [
            "source": .file(URL(fileURLWithPath: "/data/Export.geneious")),
            "source_relative_path": .string(sourceRelativePath),
        ])
        return record
    }

    /// The ids of the rows a reference bundle whose record is `envelope` shows, for the kind the record names.
    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheGeneiousNameSpaceRowNamesItsKindBuildsWordsAndFix() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.geneiousID }, "the row the notes owe")
        XCTAssertEqual(row.kinds.map(\.rawValue), ["geneiousReferenceImport"], "only a bundle decoded from a Geneious document")
        XCTAssertEqual(row.firstBuild, 1695, "60f757373 wrote the whole name into the GFF3 seqid")
        XCTAssertEqual(row.lastBuild, 15190, "Stable 2026.11.21 is the newest published build without 93666a80c")
        XCTAssertEqual(row.fixCommit, "93666a80c")
        XCTAssertTrue(row.sentence.hasPrefix("If "), "the record cannot show a name with a space")
        XCTAssertTrue(row.sentence.contains("HBB region"), "the notes' example: \(row.sentence)")
        XCTAssertTrue(row.whatToDo.contains("Geneious file again"), row.whatToDo)
    }

    func testAGeneiousImportOfStable20261121ShowsTheRowAndPreview20261122DoesNot() {
        XCTAssertTrue(shown(geneiousRecord("Lungfish 2026.11.21 (15190)")).contains(Self.geneiousID))
        XCTAssertTrue(shown(geneiousRecord("Lungfish 2026.9.4 (4362)")).contains(Self.geneiousID))
        XCTAssertFalse(shown(geneiousRecord("Lungfish 2026.11.22 (15276)")).contains(Self.geneiousID), "the fix is in it")
        XCTAssertEqual(shown(geneiousRecord("Lungfish 2026.11.21 (15190)", sourceRelativePath: "refs/genome.fasta")), [],
                       "a standalone reference was imported as it stood")
    }

    func testTheNFCoreRowSaysTheTwoPathsHeldASpace() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == Self.nfCoreID })
        XCTAssertTrue(row.sentence.hasPrefix("If two input files"), row.sentence)
        XCTAssertTrue(row.sentence.contains("differ only in capital letters and paths that held a space"),
                      "only an input on a path with a space was staged, so a clash needs both: \(row.sentence)")
        XCTAssertTrue(row.sentence.contains("ref seq.fasta and REF seq.fasta"), "the notes' example: \(row.sentence)")
    }
}
