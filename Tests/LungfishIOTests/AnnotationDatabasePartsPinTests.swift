// AnnotationDatabasePartsPinTests.swift - Two pins of what the GFF3 and GTF import does with lines that share a name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X2-8 of the backlog zero sweep. Neither test changes what the import does. The first answers
// MULTIPART-GTF-LINE-ID-BRANCH-UNREAD, which asked whether a GTF line gets an ID and so takes the branch that joins
// GFF3 lines of one ID. The second pins MULTIPART-OVERLAPPING-PARTS-REPEAT-IN-EXTRACT, where the repeat is the reading
// a programmed frameshift needs.

import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class AnnotationDatabasePartsPinTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "parts-pin")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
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

    // MARK: - MULTIPART-GTF-LINE-ID-BRANCH-UNREAD

    private static func gtfLine(_ type: String, _ start: Int, _ end: Int, phase: String = ".", _ attributes: String) -> String {
        "chr1\ttest\t\(type)\t\(start)\t\(end)\t.\t+\t\(phase)\t\(attributes)"
    }

    /// The attributes of a standard GTF line are `key "value";` pairs and none of them is spelled `ID`, so no GTF line gets
    /// an ID and none takes the branch that joins lines of one ID, type, seqid and strand. The lines below share
    /// `exon_id` across two transcripts and `protein_id` and `ccds_id` across the two CDS lines of one. If any of them
    /// were read as an ID, T1's and T2's first exons, which agree on type, seqid, strand and `exon_id`, would be one row.
    /// Four exon rows stay four, each transcript has its own exons as blocks, and the CDS lines join through their
    /// `transcript_id` as before.
    func testNoStandardGTFAttributeGivesALineAnIDSoNoGTFLineTakesTheIDBranch() async throws {
        let rows = try await importRows([
            Self.gtfLine("transcript", 1, 300, "gene_id \"G1\"; transcript_id \"T1\";"),
            Self.gtfLine("exon", 1, 100, "gene_id \"G1\"; transcript_id \"T1\"; exon_number \"1\"; exon_id \"EX1\";"),
            Self.gtfLine("exon", 201, 300, "gene_id \"G1\"; transcript_id \"T1\"; exon_number \"2\"; exon_id \"EX2\";"),
            Self.gtfLine("CDS", 11, 100, phase: "0", "gene_id \"G1\"; transcript_id \"T1\"; protein_id \"P1\"; ccds_id \"C1\";"),
            Self.gtfLine("CDS", 201, 250, phase: "0", "gene_id \"G1\"; transcript_id \"T1\"; protein_id \"P1\"; ccds_id \"C1\";"),
            Self.gtfLine("transcript", 1, 300, "gene_id \"G1\"; transcript_id \"T2\";"),
            Self.gtfLine("exon", 1, 100, "gene_id \"G1\"; transcript_id \"T2\"; exon_number \"1\"; exon_id \"EX1\";"),
            Self.gtfLine("exon", 251, 300, "gene_id \"G1\"; transcript_id \"T2\"; exon_number \"2\"; exon_id \"EX3\";"),
        ], file: "standard.gtf")

        XCTAssertTrue(
            rows.allSatisfy { row in !(row.attributes ?? "").split(separator: ";").contains { $0.hasPrefix("ID=") } },
            "no stored row carries an attribute spelled ID. \(rows.map { $0.attributes ?? "" })")
        XCTAssertEqual(rows.filter { $0.type == "exon" }.count, 4, "T1's two exons and T2's two exons, none joined by exon_id")

        let transcripts = rows.filter { $0.type == "transcript" }
        XCTAssertEqual(transcripts.count, 2)
        let t1 = try XCTUnwrap(transcripts.first { ($0.attributes ?? "").contains("transcript_id=T1") })
        XCTAssertEqual([t1.blockSizes, t1.blockStarts], ["100,100", "0,200"])
        let t2 = try XCTUnwrap(transcripts.first { ($0.attributes ?? "").contains("transcript_id=T2") })
        XCTAssertEqual([t2.blockSizes, t2.blockStarts], ["100,50", "0,250"])

        let cdsRows = rows.filter { $0.type == "CDS" }
        XCTAssertEqual(cdsRows.count, 1, "the two CDS lines of T1 are one row, joined by transcript_id")
        XCTAssertEqual([cdsRows.first?.blockSizes, cdsRows.first?.blockStarts], ["90,50", "0,190"])
    }

    // MARK: - MULTIPART-OVERLAPPING-PARTS-REPEAT-IN-EXTRACT

    /// SARS-CoV-2 ORF1ab (NC_045512.2) is `join(266..13468,13468..21555)`: a programmed ribosomal frameshift that reads
    /// base 13468 twice, once as the last base of the first part and once as the first base of the second. The two CDS
    /// parts of one ID overlap by that base and stay two overlapping blocks, so an extract repeats it. Collapsing or
    /// trimming the overlap would drop the base and shift the frame of the rest of the protein, so a fix for exon or mRNA
    /// parts must key on the type and never touch a CDS.
    func testTwoOverlappingCDSPartsOfOneGFF3IDStayOverlappingBlocksAndExtractTheOverlapTwice() async throws {
        let rows = try await importRows([
            "NC_045512.2\ttest\tCDS\t266\t13468\t.\t+\t0\tID=cds-ORF1ab;Name=ORF1ab",
            "NC_045512.2\ttest\tCDS\t13468\t21555\t.\t+\t0\tID=cds-ORF1ab;Name=ORF1ab",
        ], file: "orf1ab.gff3", chromosome: "NC_045512.2")

        let cdsRows = rows.filter { $0.type == "CDS" }
        XCTAssertEqual(cdsRows.count, 1, "the two parts of one ID are one CDS row")
        let cds = try XCTUnwrap(cdsRows.first)
        XCTAssertEqual([cds.start, cds.end], [265, 21555])
        XCTAssertEqual(cds.blockCount, 2, "both parts stay, so the overlap stays")
        XCTAssertEqual(cds.blockSizes, "13203,8088")
        XCTAssertEqual(cds.blockStarts, "0,13202", "the second block starts one base before the first ends")

        let bases = Array(String((0..<29_903).map { Array("ACGT")[$0 % 4] }))
        let extracted = try SequenceExtractor.extract(
            request: ExtractionRequest.defaultAnnotationRequest(for: cds.toAnnotation()),
            sequenceProvider: { _, start, end in
                guard start >= 0, start < end, end <= bases.count else { return nil }
                return String(bases[start..<end])
            },
            chromosomeLength: bases.count
        )
        let expected = String(bases[265..<13468]) + String(bases[13467..<21555])
        XCTAssertEqual(extracted.nucleotideSequence.count, 13203 + 8088, "base 13468 is read twice")
        XCTAssertEqual(extracted.nucleotideSequence, expected)
    }
}
