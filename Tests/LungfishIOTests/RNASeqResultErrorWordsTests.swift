// RNASeqResultErrorWordsTests.swift - The next step of an RNA-seq result's two file errors (RNASEQ-RESULT-ERRORS-NO-STEP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO

final class RNASeqResultErrorWordsTests: XCTestCase {
    /// An unreadable file and an invalid table said what went wrong and no more, so `surfaceFailureWords` filled in
    /// "Select the item again.", which does not help when the file is missing or was changed.
    func testAnUnreadableFileAndAnInvalidTableEachCarryTheirNextStep() {
        let unreadable = RNASeqResultError.unreadableFile(path: "counts/genes.counts.tsv", reason: "the file does not exist")
        XCTAssertEqual(
            unreadable.recoverySuggestion,
            "Check that the file is in the result's folder and can be read, or import or run the result again.")
        let invalid = RNASeqResultError.invalidTable(path: "genes.tsv", reason: "line 2 holds \"yes\" in not_host, which is neither true nor false")
        XCTAssertEqual(invalid.recoverySuggestion, "The file may have changed after LGE wrote it. Import or run the result again.")
    }

    /// A result whose table the reader refuses gives the table error, and that error carries the step.
    func testALoadThatRefusesATableThrowsTheErrorThatCarriesTheStep() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rnaseq-error-words-\(UUID().uuidString)", isDirectory: true)
        let bundle = folder.appendingPathComponent("x.lungfishrnaseq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = #"""
        {"schemaVersion": 1, "kind": "rnaseq-result", "modality": "bulk", "name": "x", "createdAt": "2026-11-14T12:00:00Z",
         "origin": {"kind": "imported"}, "route": {"id": "imported-table", "tool": "Not recorded", "toolVersion": "Not recorded", "settings": {}},
         "referenceSet": null, "samples": {"path": "samples.tsv", "sha256": "0"}, "genes": {"path": "genes.tsv", "sha256": "0"},
         "counts": [], "sourceFiles": [], "notHost": []}
        """#
        try Data(manifest.utf8).write(to: RNASeqResultBundle.manifestURL(in: bundle))
        try Data("sample_id\nS1\n".utf8).write(to: bundle.appendingPathComponent("samples.tsv"))
        // genes.tsv is missing, so the load cannot read it.
        XCTAssertThrowsError(try RNASeqResultBundle.load(from: bundle)) { error in
            guard case .unreadableFile(let path, _)? = error as? RNASeqResultError else { return XCTFail("\(error)") }
            XCTAssertEqual(path, "genes.tsv")
            XCTAssertEqual(
                (error as? RNASeqResultError)?.recoverySuggestion,
                "Check that the file is in the result's folder and can be read, or import or run the result again.")
        }
        try Data("gene_id\tnot_host\nG1\tyes\n".utf8).write(to: bundle.appendingPathComponent("genes.tsv"))
        XCTAssertThrowsError(try RNASeqResultBundle.load(from: bundle)) { error in
            guard case .invalidTable? = error as? RNASeqResultError else { return XCTFail("\(error)") }
            XCTAssertEqual(
                (error as? RNASeqResultError)?.recoverySuggestion,
                "The file may have changed after LGE wrote it. Import or run the result again.")
        }
    }
}
