// RNASeqResultSurfaceErrorStepTests.swift - The result view shows the step after a file error's words (RNASEQ-RESULT-ERRORS-NO-STEP, W11-1 F1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishIO
@testable import LungfishRNASeqUI

final class RNASeqResultSurfaceErrorStepTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("rnaseq-surface-step-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// A bulk result whose `samples.tsv` reads and whose `genes.tsv` is `genes`, or missing when `genes` is nil.
    private func bundle(genes: String?) throws -> URL {
        let bundle = folder.appendingPathComponent("x.lungfishrnaseq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let manifest = #"""
        {"schemaVersion": 1, "kind": "rnaseq-result", "modality": "bulk", "name": "x", "createdAt": "2026-11-14T12:00:00Z",
         "origin": {"kind": "imported"}, "route": {"id": "imported-table", "tool": "Not recorded", "toolVersion": "Not recorded", "settings": {}},
         "referenceSet": null, "samples": {"path": "samples.tsv", "sha256": "0"}, "genes": {"path": "genes.tsv", "sha256": "0"},
         "counts": [], "sourceFiles": [], "notHost": []}
        """#
        try Data(manifest.utf8).write(to: RNASeqResultBundle.manifestURL(in: bundle))
        try Data("sample_id\nS1\n".utf8).write(to: bundle.appendingPathComponent("samples.tsv"))
        if let genes { try Data(genes.utf8).write(to: bundle.appendingPathComponent("genes.tsv")) }
        return bundle
    }

    /// The result view shows `read`'s words, so they end with the step that the error carries, as `surfaceFailureWords` does.
    func testAMissingFileShowsItsWordsThenItsNextStep() throws {
        let outcome = RNASeqResultSurface.read(try bundle(genes: nil))
        guard case .failed(let words) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertTrue(words.hasPrefix("The RNA-seq result's file genes.tsv could not be read: "), words)
        XCTAssertTrue(
            words.hasSuffix(". Check that the file is in the result's folder and can be read, or import or run the result again."), words)
    }

    /// The walk of W11-1 row 2b: a `genes.tsv` whose length cell reads 12.5.
    func testAGeneLengthThatIsNotWholeShowsItsWordsThenItsNextStep() throws {
        let outcome = RNASeqResultSurface.read(try bundle(genes: "gene_id\tlength\nG1\t12.5\n"))
        XCTAssertEqual(
            outcome,
            .failed(
                "The RNA-seq result's table genes.tsv is not valid: line 2 holds \"12.5\" in length, which is not a whole number. "
                    + "The file may have changed after LGE wrote it. Import or run the result again."))
    }

    /// An error with no step of its own keeps its words as they were.
    func testAnErrorWithNoStepKeepsItsWords() throws {
        let broken = folder.appendingPathComponent("broken.lungfishrnaseq", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: RNASeqResultBundle.manifestURL(in: broken))
        XCTAssertEqual(RNASeqResultSurface.read(broken), .failed("The RNA-seq result has no readable manifest."))
    }
}
