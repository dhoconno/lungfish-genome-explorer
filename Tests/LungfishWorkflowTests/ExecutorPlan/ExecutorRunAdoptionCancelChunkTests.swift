// ExecutorRunAdoptionCancelChunkTests.swift - A cancel ends the read of a sample's count table at the next chunk of 4096
// lines and not at the end of the table (RNASEQ-ADOPT-CANCEL-BETWEEN-SAMPLES)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `adoptCounts` runs as one call on the import's task, and its loop over samples looks at cancellation once for each
// sample. These cases pin the check inside a sample's read. A task that is cancelled before the read starts stands for a
// cancel that arrives while the read is under way, since the read looks again every 4096 lines. The table is longer than
// one chunk and holds a count that is no number past the first chunk, so a read that goes on to the end throws that
// refusal and a read that stops at the chunk throws `CancellationError`.

import XCTest
import Foundation
import LungfishTestSupport
@testable import LungfishWorkflow

final class ExecutorRunAdoptionCancelChunkTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "ExecutorRunAdoptionCancelChunk") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// More genes than one chunk of 4096 lines.
    private static let genes = 6_000
    /// The line, counting from 1, whose count is no number. It lies past the first chunk.
    private static let badLine = 5_000

    private func write(_ lines: [String], named name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    /// A `ReadsPerGene.out.tab` of its four N_ lines and the genes, with a count that is no number on `badLine` when given.
    private func geneCountsTable(badAt badLine: Int?) throws -> URL {
        var lines = STARCountTableReader.geneCountsTotals.map { "\($0)\t0\t0\t0" }
            + (0..<Self.genes).map { "G\($0)\t1\t1\t0" }
        if let badLine { lines[badLine - 1] = "G\(badLine)\tx\t1\t0" }
        return try write(lines, named: "ReadsPerGene.out.tab")
    }

    /// A featureCounts table of one BAM and its genes, with a count that is no number on `badLine` when given.
    private func featureCountsTable(badAt badLine: Int?) throws -> (table: URL, summary: URL) {
        var lines = ["# Program:featureCounts v2.0.6; Command:\"featureCounts\"", "Geneid\tChr\tStart\tEnd\tStrand\tLength\tS1.bam"]
            + (0..<Self.genes).map { "G\($0)\tchr1\t1\t10\t+\t10\t1" }
        if let badLine { lines[badLine - 1] = "G\(badLine)\tchr1\t1\t10\t+\t10\tx" }
        return (try write(lines, named: "counts.txt"), try write(["Status\tS1.bam", "Assigned\t1"], named: "counts.txt.summary"))
    }

    /// How `read` ends on a task that is cancelled before it starts.
    private func readCancelled<T: Sendable>(_ read: @escaping @Sendable () throws -> T) async -> Result<T, any Error> {
        await Task { () -> Result<T, any Error> in
            withUnsafeCurrentTask { $0?.cancel() }
            return Result { try read() }
        }.value
    }

    func testACancelledReadOfAGeneCountsTableEndsAtTheNextChunkAndNotAtTheEnd() async throws {
        let bad = try geneCountsTable(badAt: Self.badLine)
        switch await readCancelled({ try STARCountTableReader.readGeneCounts(bad, label: "ReadsPerGene.out.tab") }) {
        case .success: XCTFail("The read of a cancelled task went on to the end of the table")
        case .failure(let error): XCTAssertTrue(error is CancellationError, "\(error)")
        }
        let good = try geneCountsTable(badAt: nil)
        XCTAssertEqual(try STARCountTableReader.readGeneCounts(good, label: "ReadsPerGene.out.tab").genes.count, Self.genes,
                       "a read that is not cancelled reads the whole table")
    }

    func testACancelledReadOfAFeatureCountsTableEndsAtTheNextChunkAndNotAtTheEnd() async throws {
        let bad = try featureCountsTable(badAt: Self.badLine)
        let outcome = await readCancelled({
            try STARCountTableReader.readFeatureCounts(
                table: bad.table, summary: bad.summary, label: "counts.txt", summaryLabel: "counts.txt.summary")
        })
        switch outcome {
        case .success: XCTFail("The read of a cancelled task went on to the end of the table")
        case .failure(let error): XCTAssertTrue(error is CancellationError, "\(error)")
        }
        let good = try featureCountsTable(badAt: nil)
        let read = try STARCountTableReader.readFeatureCounts(
            table: good.table, summary: good.summary, label: "counts.txt", summaryLabel: "counts.txt.summary")
        XCTAssertEqual(read.genes.count, Self.genes, "a read that is not cancelled reads the whole table")
    }
}
