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

    /// The warnings of the last ``importRows(_:file:)``, as the import route hands them on.
    private var importWarnings: [String] = []

    /// Imports `lines` and returns every row stored on chr1.
    private func importRows(_ lines: [String], file: String) async throws -> [AnnotationDatabaseRecord] {
        let sourceURL = root.appendingPathComponent(file)
        try (lines.joined(separator: "\n") + "\n").write(to: sourceURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(file).db")
        importWarnings = try await AnnotationDatabase.createFromGFF3(countingRepeatsIn: sourceURL, outputURL: databaseURL).warnings
        return try AnnotationDatabase(url: databaseURL).queryByRegion(chromosome: "chr1", start: 0, end: 100_000, limit: 1000)
    }

    /// The ruling's words for m1, written out so that a change to them shows here.
    private static let m1Warning = "The transcript m1 has exons on another sequence or strand, as in trans-splicing. LGE builds "
        + "its blocks from the exons on its own sequence and strand, so extract the others on their own."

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
        XCTAssertEqual(importWarnings, [Self.m1Warning], "one warning for m1, though it set aside two exons")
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
        XCTAssertEqual(importWarnings.count, 1)
        XCTAssertTrue(importWarnings.first?.hasPrefix("The transcript m3 has exons on another sequence or strand") == true)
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
        XCTAssertEqual(importWarnings, [], "a transcript whose exons are all on its sequence and strand draws no warning")
    }

    /// A GTF transcript joins its exons by transcript_id on one sequence, so only the strand can set one aside. Its exon on
    /// the other strand gives no block, and the warning names the transcript_id.
    func testAGTFTranscriptSetsAsideItsExonOnTheOtherStrand() async throws {
        let rows = try await importRows([
            "chr1\ttest\ttranscript\t1\t300\t.\t+\t.\tgene_id \"g1\"; transcript_id \"t1\";",
            "chr1\ttest\texon\t1\t40\t.\t+\t.\tgene_id \"g1\"; transcript_id \"t1\";",
            "chr1\ttest\texon\t101\t140\t.\t+\t.\tgene_id \"g1\"; transcript_id \"t1\";",
            "chr1\ttest\texon\t201\t240\t.\t-\t.\tgene_id \"g1\"; transcript_id \"t1\";",
        ], file: "strand.gtf")

        let transcript = try XCTUnwrap(rows.first { $0.type == "transcript" })
        XCTAssertEqual(transcript.blockCount, 2)
        XCTAssertEqual(transcript.blockStarts, "0,100")
        XCTAssertEqual(importWarnings.count, 1)
        XCTAssertTrue(importWarnings.first?.hasPrefix("The transcript t1 has exons") == true)
    }

    /// An mRNA left with one exon on its own sequence and strand falls back to its own line as its extent, with no blocks.
    func testAnMRNALeftWithOneExonKeepsItsLineAsItsExtent() async throws {
        let rows = try await importRows([
            "chr1\ttest\tmRNA\t1\t300\t.\t+\t.\tID=m4;Name=M4",
            "chr1\ttest\texon\t1\t40\t.\t+\t.\tID=f1;Parent=m4",
            "chr1\ttest\texon\t201\t240\t.\t-\t.\tID=f2;Parent=m4",
        ], file: "one-left.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual([mRNA.start, mRNA.end], [0, 300])
        XCTAssertNil(mRNA.blockCount)
        XCTAssertNil(mRNA.blockSizes)
        XCTAssertNil(mRNA.blockStarts)
        XCTAssertEqual(importWarnings.count, 1)
        XCTAssertTrue(importWarnings.first?.hasPrefix("The transcript m4 has exons on another sequence or strand") == true)
    }

    /// A split mRNA left with one exon on its own sequence and strand falls back to its own lines as its blocks.
    func testASplitMRNALeftWithOneExonKeepsItsLinesAsItsBlocks() async throws {
        let rows = try await importRows([
            "chr1\ttest\tmRNA\t1\t100\t.\t+\t.\tID=m5;Name=M5",
            "chr1\ttest\tmRNA\t201\t300\t.\t+\t.\tID=m5;Name=M5",
            "chr1\ttest\texon\t1\t40\t.\t+\t.\tID=g1;Parent=m5",
            "chr2\ttest\texon\t241\t260\t.\t+\t.\tID=g2;Parent=m5",
        ], file: "split-one-left.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual(mRNA.blockCount, 2)
        XCTAssertEqual(mRNA.blockSizes, "100,100")
        XCTAssertEqual(mRNA.blockStarts, "0,200")
        XCTAssertEqual(importWarnings.count, 1)
    }
}
