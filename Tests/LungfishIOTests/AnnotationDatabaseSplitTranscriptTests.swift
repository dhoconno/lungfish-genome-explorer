// AnnotationDatabaseSplitTranscriptTests.swift - A GFF3 or GTF import stores each transcript with its exon blocks
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X2-8 of the backlog zero sweep. A transcript on one line has its blocks from the exons that name it. A transcript
// whose ID is on several lines took the multi-part path, which makes blocks from the lines of the transcript itself and
// never joins its exons, so its row held the spans of its lines with their introns, or no blocks when the lines gave one
// interval (GFF3-MRNA-SPLIT-ID-NO-BLOCKS).

import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class AnnotationDatabaseSplitTranscriptTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "split-transcript")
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

    /// Imports `lines` and returns every row stored on `chromosome`.
    private func importRows(
        _ lines: [String], file: String, chromosome: String = "chr1"
    ) async throws -> [AnnotationDatabaseRecord] {
        let sourceURL = root.appendingPathComponent(file)
        try (lines.joined(separator: "\n") + "\n").write(to: sourceURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(file).db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: sourceURL, outputURL: databaseURL)
        return try AnnotationDatabase(url: databaseURL).queryByRegion(
            chromosome: chromosome, start: 0, end: 100_000, limit: 1000)
    }

    /// What Extract Sequence gives for a row: the app's default request on the row's annotation.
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

    // MARK: - GFF3-MRNA-SPLIT-ID-NO-BLOCKS

    /// One mRNA whose ID is on two lines that cover different spans, with the four exons that name the ID as their
    /// Parent. The row holds the exons as blocks, and Extract Sequence joins the exons and not the two spans.
    func testAnMRNAWhoseIDSpansTwoLinesThatDifferStoresItsExonBlocks() async throws {
        let rows = try await importRows([
            "chr1\ttest\tgene\t1\t300\t.\t+\t.\tID=gene1;Name=G1",
            "chr1\ttest\tmRNA\t1\t100\t.\t+\t.\tID=rna1;Parent=gene1;Name=T1;Note=first part",
            "chr1\ttest\tmRNA\t201\t300\t.\t+\t.\tID=rna1;Parent=gene1;Name=T1;Note=second part",
            "chr1\ttest\texon\t1\t40\t.\t+\t.\tID=exon1;Parent=rna1",
            "chr1\ttest\texon\t61\t100\t.\t+\t.\tID=exon2;Parent=rna1",
            "chr1\ttest\texon\t201\t240\t.\t+\t.\tID=exon3;Parent=rna1",
            "chr1\ttest\texon\t261\t300\t.\t+\t.\tID=exon4;Parent=rna1",
        ], file: "split-mrna.gff3")

        let mRNAs = rows.filter { $0.type == "mRNA" }
        XCTAssertEqual(mRNAs.count, 1, "the two lines of one ID are one mRNA row")
        let mRNA = try XCTUnwrap(mRNAs.first)
        XCTAssertEqual([mRNA.start, mRNA.end], [0, 300])
        XCTAssertEqual(mRNA.blockCount, 4, "one block for each exon")
        XCTAssertEqual(mRNA.blockSizes, "40,40,40,40")
        XCTAssertEqual(mRNA.blockStarts, "0,60,200,260")
        let genome = Self.genome(300)
        XCTAssertEqual(
            try extract(mRNA, genome: genome).nucleotideSequence,
            Self.slices(genome, [0..<40, 60..<100, 200..<240, 260..<300]),
            "the exons joined, with no intron"
        )
        XCTAssertEqual(rows.filter { $0.type == "exon" }.count, 4, "each exon keeps its own row")
    }

    /// The same line twice with a different Note is not an exact repeat, so both lines are kept. They give one interval,
    /// and the exons that name the ID still give the row its two blocks.
    func testAnMRNALineWrittenTwiceWithDifferentNotesStoresItsExonBlocks() async throws {
        let rows = try await importRows([
            "chr1\ttest\tmRNA\t1\t100\t.\t+\t.\tID=rna1;Name=T1;Note=from the first file",
            "chr1\ttest\tmRNA\t1\t100\t.\t+\t.\tID=rna1;Name=T1;Note=from the second file",
            "chr1\ttest\texon\t1\t40\t.\t+\t.\tID=exon1;Parent=rna1",
            "chr1\ttest\texon\t61\t100\t.\t+\t.\tID=exon2;Parent=rna1",
        ], file: "twice-mrna.gff3")

        let mRNAs = rows.filter { $0.type == "mRNA" }
        XCTAssertEqual(mRNAs.count, 1, "the two lines of one ID are one mRNA row")
        let mRNA = try XCTUnwrap(mRNAs.first)
        XCTAssertEqual(mRNA.blockCount, 2, "one block for each exon")
        XCTAssertEqual(mRNA.blockSizes, "40,40")
        XCTAssertEqual(mRNA.blockStarts, "0,60")
    }

    /// A transcript on several lines whose only children are CDS lines keeps its lines as blocks, as LGE's own GFF3
    /// export writes it. Only exons give blocks to a transcript that is on more than one line.
    func testASplitMRNAWithOnlyCDSChildrenKeepsItsLinesAsBlocks() async throws {
        let rows = try await importRows([
            "chr1\ttest\tmRNA\t1\t100\t.\t+\t.\tID=rna1;Name=T1",
            "chr1\ttest\tmRNA\t201\t300\t.\t+\t.\tID=rna1;Name=T1",
            "chr1\ttest\tCDS\t11\t100\t.\t+\t0\tID=cds1;Parent=rna1",
            "chr1\ttest\tCDS\t201\t250\t.\t+\t0\tID=cds1;Parent=rna1",
        ], file: "cds-children.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual(mRNA.blockCount, 2, "one block for each line of the mRNA")
        XCTAssertEqual(mRNA.blockSizes, "100,100")
        XCTAssertEqual(mRNA.blockStarts, "0,200")
    }

    /// A transcript on several lines with one exon child keeps its lines as blocks. One exon cannot describe parts that
    /// differ, and taking it would store the row with no blocks, so an extract would hold the gap between its lines.
    func testASplitMRNAWithOneExonChildKeepsItsLinesAsBlocks() async throws {
        let rows = try await importRows([
            "chr1\ttest\tmRNA\t1\t100\t.\t+\t.\tID=rna1;Name=T1",
            "chr1\ttest\tmRNA\t201\t300\t.\t+\t.\tID=rna1;Name=T1",
            "chr1\ttest\texon\t1\t100\t.\t+\t.\tID=exon1;Parent=rna1",
        ], file: "one-exon.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual(mRNA.blockCount, 2, "one block for each line of the mRNA")
        XCTAssertEqual(mRNA.blockSizes, "100,100")
        XCTAssertEqual(mRNA.blockStarts, "0,200")
    }

    // MARK: - GTF-PARTS-COMMENT-WRONG-FOR-GFF3-TRANSCRIPTS

    /// A GFF3 transcript with no ID and a transcript_id, whose exons carry the same transcript_id and name the gene as their
    /// Parent. No Parent can name a transcript with no ID, so the transcript_id joins the exons to it. At the base the mRNA
    /// kept one part, with its three exon rows beside it, which is what earns the words for a GTF track stored in parts.
    func testAGFF3TranscriptWithNoIDHasItsExonBlocksThroughTheirTranscriptID() async throws {
        let rows = try await importRows([
            "chr1\ttest\tgene\t100\t600\t.\t+\t.\tID=gene1;Name=G1",
            "chr1\ttest\tmRNA\t100\t600\t.\t+\t.\tParent=gene1;Name=M1;transcript_id=T1",
            "chr1\ttest\texon\t100\t200\t.\t+\t.\tParent=gene1;transcript_id=T1",
            "chr1\ttest\texon\t300\t400\t.\t+\t.\tParent=gene1;transcript_id=T1",
            "chr1\ttest\texon\t500\t600\t.\t+\t.\tParent=gene1;transcript_id=T1",
        ], file: "no-id-mrna.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual(mRNA.blockCount, 3, "one block for each exon")
        XCTAssertEqual(mRNA.blockSizes, "101,101,101")
        XCTAssertEqual(mRNA.blockStarts, "0,200,400")
        XCTAssertEqual(rows.filter { $0.type == "exon" }.count, 3, "each exon keeps its own row")
    }

    /// The control, the same transcript with an ID that its exons name as their Parent while they carry its transcript_id
    /// too. Its blocks come from the Parent, once each, and the transcript_id adds none.
    func testAGFF3TranscriptWithAnIDAndExonsThatAlsoCarryItsTranscriptIDHasEachExonOnce() async throws {
        let rows = try await importRows([
            "chr1\ttest\tgene\t100\t600\t.\t+\t.\tID=gene1;Name=G1",
            "chr1\ttest\tmRNA\t100\t600\t.\t+\t.\tID=m1;Parent=gene1;Name=M1;transcript_id=T1",
            "chr1\ttest\texon\t100\t200\t.\t+\t.\tID=ex1;Parent=m1;transcript_id=T1",
            "chr1\ttest\texon\t300\t400\t.\t+\t.\tID=ex2;Parent=m1;transcript_id=T1",
            "chr1\ttest\texon\t500\t600\t.\t+\t.\tID=ex3;Parent=m1;transcript_id=T1",
        ], file: "id-mrna.gff3")

        let mRNA = try XCTUnwrap(rows.first { $0.type == "mRNA" })
        XCTAssertEqual(mRNA.blockCount, 3)
        XCTAssertEqual(mRNA.blockSizes, "101,101,101")
        XCTAssertEqual(mRNA.blockStarts, "0,200,400")
    }
}
