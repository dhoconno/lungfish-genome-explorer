// AnnotationDatabaseStrandSetAsideProbeTests.swift - Strand shapes real GFF3 writers use keep a transcript's exons
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe lane PRB3 of backlog zero (GFF3-MIS-STRANDED-TRANSCRIPT-EXONS-SET-ASIDE, ruling BP3 Q3). Since GXI a
// transcript's blocks come only from exons on its own sequence and strand (`AnnotationDatabaseRecord.keepsPart`), and
// when every exon is set aside the row falls back to its whole span, so Extract Sequence gains intron bases. This pin
// holds that the strand shapes real writers put in a file keep every exon as a block, with no warning: a transcript
// and its exons on one strand (`+` and `-`), a transcript line with strand `.` over stranded exons, and exons with
// strand `.` under a stranded transcript line.

import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class AnnotationDatabaseStrandSetAsideProbeTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "prb3-strand")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A chromosome whose neighbouring bases differ, so a slice read from the wrong place shows.
    private static let genome: String = {
        let bases = Array("ACGT")
        return String((0..<4000).map { bases[($0 * 7 + $0 / 3) % 4] })
    }()

    /// One mRNA of three 100-base exons with 200-base introns, at `base` (1-based), with the strands given.
    private static func transcript(_ name: String, at base: Int, strand: String, exons: [String]) -> [String] {
        var lines = ["chr1\tprobe\tmRNA\t\(base)\t\(base + 699)\t.\t\(strand)\t.\tID=\(name);Name=\(name)"]
        for (index, exonStrand) in exons.enumerated() {
            let start = base + index * 300
            lines.append("chr1\tprobe\texon\t\(start)\t\(start + 99)\t.\t\(exonStrand)\t.\tID=\(name)-e\(index + 1);Parent=\(name)")
        }
        return lines
    }

    func testRealWriterStrandShapesKeepEveryExonAsABlock() async throws {
        let lines = ["##gff-version 3"]
            + Self.transcript("tx_plus", at: 1, strand: "+", exons: ["+", "+", "+"])
            + Self.transcript("tx_minus", at: 901, strand: "-", exons: ["-", "-", "-"])
            + Self.transcript("tx_dot", at: 1801, strand: ".", exons: ["+", "+", "+"])
            + Self.transcript("tx_exon_dot", at: 2701, strand: "+", exons: [".", ".", "."])
        let sourceURL = root.appendingPathComponent("shapes.gff3")
        try (lines.joined(separator: "\n") + "\n").write(to: sourceURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("shapes.db")
        let warnings = try await AnnotationDatabase.createFromGFF3(countingRepeatsIn: sourceURL, outputURL: databaseURL).warnings
        XCTAssertEqual(warnings, [])

        let rows = try AnnotationDatabase(url: databaseURL)
            .queryByRegion(chromosome: "chr1", start: 0, end: 100_000, limit: 1000)
            .filter { $0.type == "mRNA" }
        XCTAssertEqual(rows.count, 4)
        let bases = Array(Self.genome)
        for row in rows {
            XCTAssertEqual(row.blockCount, 3, "\(row.name) lost an exon block")
            let result = try SequenceExtractor.extract(
                request: ExtractionRequest.defaultAnnotationRequest(for: row.toAnnotation()),
                sequenceProvider: { _, start, end in
                    guard start >= 0, start < end, end <= bases.count else { return nil }
                    return String(bases[start..<end])
                },
                chromosomeLength: bases.count
            )
            XCTAssertEqual(result.nucleotideSequence.count, 300, "\(row.name) extract is not the 300 exon bases")
        }
    }

    /// NCBI writes a trans-spliced mRNA (such as mod(mdg4)) as one line per strand under one ID, each line spanning
    /// only its own exons. Each part keeps the exons on its strand, so neither part's extract holds an intron base.
    func testNCBISplitTransSplicedMRNAPartsHoldOnlyExonBases() async throws {
        let lines = [
            "##gff-version 3",
            "chr1\tprobe\tmRNA\t1\t100\t.\t+\t.\tID=tx_split;Name=tx_split;part=1/2",
            "chr1\tprobe\tmRNA\t301\t700\t.\t-\t.\tID=tx_split;Name=tx_split;part=2/2",
            "chr1\tprobe\texon\t1\t100\t.\t+\t.\tID=tx_split-e1;Parent=tx_split",
            "chr1\tprobe\texon\t301\t400\t.\t-\t.\tID=tx_split-e2;Parent=tx_split",
            "chr1\tprobe\texon\t601\t700\t.\t-\t.\tID=tx_split-e3;Parent=tx_split",
        ]
        let sourceURL = root.appendingPathComponent("split.gff3")
        try (lines.joined(separator: "\n") + "\n").write(to: sourceURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("split.db")
        _ = try await AnnotationDatabase.createFromGFF3(countingRepeatsIn: sourceURL, outputURL: databaseURL)

        let parts = try AnnotationDatabase(url: databaseURL)
            .queryByRegion(chromosome: "chr1", start: 0, end: 100_000, limit: 1000)
            .filter { $0.type == "mRNA" }
            .sorted { $0.start < $1.start }
        XCTAssertEqual(parts.map(\.strand), ["+", "-"])
        let bases = Array(Self.genome)
        let lengths = try parts.map { row in
            try SequenceExtractor.extract(
                request: ExtractionRequest.defaultAnnotationRequest(for: row.toAnnotation()),
                sequenceProvider: { _, start, end in
                    guard start >= 0, start < end, end <= bases.count else { return nil }
                    return String(bases[start..<end])
                },
                chromosomeLength: bases.count
            ).nucleotideSequence.count
        }
        XCTAssertEqual(lengths, [100, 200], "a part's extract holds intron bases")
    }
}
