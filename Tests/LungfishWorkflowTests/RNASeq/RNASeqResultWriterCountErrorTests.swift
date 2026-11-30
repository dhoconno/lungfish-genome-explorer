// RNASeqResultWriterCountErrorTests.swift - The writer's count-row error names the count file (RNASEQ-TABLE-ERROR-WORDS (a), W11-1 F2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow

final class RNASeqResultWriterCountErrorTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-writer-count-error") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// `tsvData` names the file it is given, so the writer must give it the path of the table it is writing. Until it did,
    /// the error named the placeholder `counts`.
    func testAShortCountRowNamesTheFileTheWriterWouldHaveWritten() throws {
        let writer = RNASeqResultWriter(provenanceWriter: ProvenanceWriter(signingProvider: nil))
        let short = RNASeqCountTable(sampleIDs: ["B1", "B2"], rows: [.init(id: "G1", counts: [1, 2]), .init(id: "G2", counts: [3])])
        let cases: [(input: RNASeqResultWriter.CountInput, path: String)] = [
            (.init(rows: .gene, column: .default, unit: .reads, table: short), "counts/genes.counts.tsv"),
            (.init(rows: .gene, column: .masked, unit: .reads, table: short), "counts/genes.masked.tsv"),
            (.init(rows: .transcript, column: .default, unit: .estimated, table: short), "counts/transcripts.counts.tsv"),
        ]
        for (input, path) in cases {
            let stage = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            XCTAssertThrowsError(try writer.writeCounts([input], into: stage), path) { error in
                XCTAssertEqual(
                    error as? RNASeqResultError, .invalidTable(path: path, reason: "the row of G2 holds 1 count for 2 samples"), path)
            }
        }
    }
}
