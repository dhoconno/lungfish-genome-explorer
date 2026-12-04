// AnnotationDatabaseTransSplicingTests.swift - A transcript's blocks come only from exons on its own sequence and strand
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane GXI of backlog zero wave 3 (GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID, ruling W3-BIO-A). The import keyed a transcript's
// children by Parent alone, so an exon on another sequence or on the other strand became one of its blocks, and Extract
// Sequence read that exon's coordinates on the transcript's own sequence: wrong bases with no words.

import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class AnnotationDatabaseTransSplicingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "trans-splicing")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A chromosome of `length` bases whose neighbours differ, so a slice read from the wrong place shows.
    private static func genome(_ length: Int) -> String {
        let bases = Array("ACGT")
        return String((0..<length).map { bases[($0 * 7 + $0 / 3) % 4] })
    }

    /// The bases of `genome` over each 0-based half-open range, joined in the order given.
    private static func slices(_ genome: String, _ ranges: [Range<Int>]) -> String {
        let bases = Array(genome)
        return ranges.map { String(bases[$0]) }.joined()
    }

    /// Imports `lines` and returns every row stored on chr1.
    private func importRows(_ lines: [String], file: String) async throws -> [AnnotationDatabaseRecord] {
        let sourceURL = root.appendingPathComponent(file)
        try (lines.joined(separator: "\n") + "\n").write(to: sourceURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(file).db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: sourceURL, outputURL: databaseURL)
        return try AnnotationDatabase(url: databaseURL).queryByRegion(chromosome: "chr1", start: 0, end: 100_000, limit: 1000)
    }

    /// What Extract Sequence gives for a row: the app's default request on the row's annotation, read from chr1.
    private func extract(_ row: AnnotationDatabaseRecord, genome: String) throws -> LungfishCore.ExtractionResult {
        let bases = Array(genome)
        return try SequenceExtractor.extract(
            request: ExtractionRequest.defaultAnnotationRequest(for: row.toAnnotation()),
            sequenceProvider: { _, start, end in
                guard start >= 0, start < end, end <= bases.count else { return nil }
                return String(bases[start..<end])
            },
            chromosomeLength: bases.count
        )
    }

    /// The probe's file: mRNA m1 on chr1 `+`, with exons e1 and e2 on `+`, e3 on `-` inside its span, and e4 on chr2 at
    /// coordinates inside its span. All four name m1 as their Parent.
    private static let probeLines = [
        "chr1\ttest\tmRNA\t1\t300\t.\t+\t.\tID=m1;Name=M1",
        "chr1\ttest\texon\t1\t40\t.\t+\t.\tID=e1;Parent=m1",
        "chr1\ttest\texon\t101\t140\t.\t+\t.\tID=e2;Parent=m1",
        "chr1\ttest\texon\t201\t240\t.\t-\t.\tID=e3;Parent=m1",
        "chr2\ttest\texon\t261\t300\t.\t+\t.\tID=e4;Parent=m1",
    ]

    // MARK: - GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID

    /// The probe. The mRNA's blocks are e1 and e2 only, and Extract Sequence gives e1 then e2. At the base e3 and e4 were
    /// blocks too, so the extract held 80 more bases: chr1's bases at e3 on the wrong strand, and chr1's bases at e4's chr2
    /// coordinates.
    func testAnMRNAKeepsOnlyTheExonsOnItsOwnSequenceAndStrandAsBlocks() async throws {
        let rows = try await importRows(Self.probeLines, file: "probe.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual([mRNA.start, mRNA.end], [0, 300])
        XCTAssertEqual(mRNA.blockCount, 2, "e1 and e2 only")
        XCTAssertEqual(mRNA.blockSizes, "40,40")
        XCTAssertEqual(mRNA.blockStarts, "0,100")
        let genome = Self.genome(300)
        XCTAssertEqual(
            try extract(mRNA, genome: genome).nucleotideSequence,
            Self.slices(genome, [0..<40, 100..<140]),
            "the extract is e1 then e2, with nothing read at e3 or at e4's chr2 coordinates"
        )
        XCTAssertEqual(rows.filter { $0.type == "exon" }.count, 3, "e1, e2 and e3 keep their own rows on chr1")
    }

    /// The same test on the multi-part path: an mRNA whose ID is on two lines. Its blocks are the three exons on chr1 `+`,
    /// and neither the exon on chr2 nor the one on `-` adds a block.
    func testASplitMRNAKeepsOnlyTheExonsOnItsOwnSequenceAndStrandAsBlocks() async throws {
        let rows = try await importRows([
            "chr1\ttest\tmRNA\t1\t100\t.\t+\t.\tID=m3;Name=M3",
            "chr1\ttest\tmRNA\t201\t300\t.\t+\t.\tID=m3;Name=M3",
            "chr1\ttest\texon\t1\t40\t.\t+\t.\tID=x1;Parent=m3",
            "chr1\ttest\texon\t61\t100\t.\t+\t.\tID=x2;Parent=m3",
            "chr1\ttest\texon\t201\t240\t.\t+\t.\tID=x3;Parent=m3",
            "chr2\ttest\texon\t241\t260\t.\t+\t.\tID=x4;Parent=m3",
            "chr1\ttest\texon\t261\t300\t.\t-\t.\tID=x5;Parent=m3",
        ], file: "split.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual([mRNA.start, mRNA.end], [0, 300])
        XCTAssertEqual(mRNA.blockCount, 3, "x1, x2 and x3 only")
        XCTAssertEqual(mRNA.blockSizes, "40,40,40")
        XCTAssertEqual(mRNA.blockStarts, "0,60,200")
        let genome = Self.genome(300)
        XCTAssertEqual(
            try extract(mRNA, genome: genome).nucleotideSequence,
            Self.slices(genome, [0..<40, 60..<100, 200..<240])
        )
    }

    /// An exon whose strand is `.` says nothing against the transcript's strand, so it stays a block.
    func testAnExonWithNoStrandStaysABlock() async throws {
        let rows = try await importRows([
            "chr1\ttest\tmRNA\t1\t300\t.\t+\t.\tID=m2;Name=M2",
            "chr1\ttest\texon\t1\t40\t.\t+\t.\tID=d1;Parent=m2",
            "chr1\ttest\texon\t101\t140\t.\t.\t.\tID=d2;Parent=m2",
        ], file: "no-strand.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual(mRNA.blockCount, 2, "d1 and d2")
        XCTAssertEqual(mRNA.blockSizes, "40,40")
        XCTAssertEqual(mRNA.blockStarts, "0,100")
    }
}
