// RNASeqBulkQualityStepTests.swift - A file error of the quality read ends with its next step (RNASEQ-BULK-MODEL-ERROR-NO-STEP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The result view puts the step of a file error after its words (`RNASeqResultSurfaceErrorStepTests`). The bulk view's quality
// read runs the same checks again, so a file error that it meets ends the same way, and `lungfish-cli rnaseq quality` prints
// the same words. A result whose files are as LGE wrote them cannot reach the error, since a changed file is refused by its
// sha256 first, so the result here lists the sha256 of a table that does not read.

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

final class RNASeqBulkQualityStepTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-bulk-step") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// The named result with a `genes.tsv` that the reader refuses, listed in the manifest under its own sha256, so the
    /// checks pass and only the load fails.
    private func resultWithAnInvalidGenesTable() throws -> URL {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        let manifestURL = RNASeqResultBundle.manifestURL(in: url)
        var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        var entry = try XCTUnwrap(manifest["genes"] as? [String: Any])
        let genes = url.appendingPathComponent(try XCTUnwrap(entry["path"] as? String))
        try Data("gene_id\tlength\nG1\t12.5\n".utf8).write(to: genes)
        entry["sha256"] = try RNASeqResultBundle.sha256Hex(fileAt: genes)
        manifest["genes"] = entry
        try JSONSerialization.data(withJSONObject: manifest).write(to: manifestURL)
        return url
    }

    func testAFileErrorOfTheQualityReadEndsWithTheStepAndThePeriodOfTheResultView() throws {
        let url = try resultWithAnInvalidGenesTable()
        guard case .failed(let viewWords) = RNASeqResultSurface.read(url) else { return XCTFail("the result view read the table") }
        XCTAssertTrue(viewWords.hasSuffix(" The file may have changed after LGE wrote it. Import or run the result again."), viewWords)
        guard case .failed(let words) = RNASeqBulkModel.readQuality(url) else { return XCTFail("the quality read did not refuse") }
        XCTAssertEqual(words, "named.lungfishrnaseq cannot be read. " + viewWords)
    }

    /// An error with no step keeps its words as they were, which already end in a period.
    func testAFileErrorWithNoStepKeepsItsWords() throws {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        try FileManager.default.removeItem(at: RNASeqResultBundle.manifestURL(in: url))
        XCTAssertEqual(
            RNASeqBulkModel.readQuality(url),
            .failed("named.lungfishrnaseq cannot be read. The RNA-seq result has no readable manifest."))
    }
}
