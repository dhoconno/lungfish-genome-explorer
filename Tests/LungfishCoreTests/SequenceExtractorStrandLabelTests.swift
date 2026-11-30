// SequenceExtractorStrandLabelTests.swift - a minus feature written as stored says its bases read as the plus strand
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// PROBE-S1 items 2 and 3 (PR-10 row 7, EXTRACT-STRAND-HELP). `--strand -` without `--reverse-complement`,
/// and the app's Extract dialog with Reverse complement off, write a minus feature's plus-strand bases. The
/// header says so with `[plus-strand bases]`. A turned minus feature and a plus feature keep their headers.
final class SequenceExtractorStrandLabelTests: XCTestCase {
    private static let genome = String(repeating: "ACGTTGCA", count: 250)

    private func header(strand: Strand, reverseComplement: Bool) throws -> String {
        let annotation = SequenceAnnotation(
            type: .gene, name: "GENEB", chromosome: "chrT", start: 1000, end: 1400, strand: strand
        )
        return try SequenceExtractor.extract(
            request: ExtractionRequest(source: .annotation(annotation), reverseComplement: reverseComplement),
            sequenceProvider: { _, start, end in String(Self.genome.dropFirst(start).prefix(end - start)) },
            chromosomeLength: Self.genome.count
        ).fastaHeader
    }

    func testAMinusFeatureNotTurnedSaysItsBasesReadAsThePlusStrand() throws {
        XCTAssertEqual(
            try header(strand: .reverse, reverseComplement: false),
            "GENEB [chrT:1001-1400, 1-based] [gene] [strand: -] [plus-strand bases] [400 bp]"
        )
    }

    func testATurnedMinusFeatureKeepsItsHeader() throws {
        XCTAssertEqual(
            try header(strand: .reverse, reverseComplement: true),
            "GENEB [chrT:1001-1400, 1-based] [gene] [strand: -] [reverse complement] [feature orientation] [400 bp]"
        )
    }

    func testAPlusFeatureKeepsItsHeader() throws {
        XCTAssertEqual(
            try header(strand: .forward, reverseComplement: false),
            "GENEB [chrT:1001-1400, 1-based] [gene] [strand: +] [400 bp]"
        )
    }

    /// A minus feature of two parts, joined and not turned, reads as the plus strand in genomic order (STR review B1).
    func testAJoinedMinusFeatureNotTurnedJoinsItsPartsInPlusStrandOrder() throws {
        let result = try joined(reverseComplement: false)
        XCTAssertEqual(result.nucleotideSequence, "TGCAA" + "ACGTT", "A then B on the plus strand, not B then A")
        XCTAssertEqual(
            result.fastaHeader,
            "GENEJ [chrT:101-205, 1-based] [mRNA] [strand: -] [plus-strand bases] [exons concatenated] [10 bp]"
        )
    }

    func testAJoinedMinusFeatureTurnedKeepsItsBasesAndHeader() throws {
        let result = try joined(reverseComplement: true)
        XCTAssertEqual(result.nucleotideSequence, "AACGTTTGCA")
        XCTAssertEqual(
            result.fastaHeader,
            "GENEJ [chrT:101-205, 1-based] [mRNA] [strand: -] [reverse complement] [exons concatenated] [feature orientation] [10 bp]"
        )
    }

    private func joined(reverseComplement: Bool) throws -> ExtractionResult {
        let annotation = SequenceAnnotation(
            type: .mRNA, name: "GENEJ", chromosome: "chrT",
            intervals: [AnnotationInterval(start: 100, end: 105), AnnotationInterval(start: 200, end: 205)],
            strand: .reverse
        )
        return try SequenceExtractor.extract(
            request: ExtractionRequest(
                source: .annotation(annotation), reverseComplement: reverseComplement, concatenateExons: true
            ),
            sequenceProvider: { _, start, end in String(Self.genome.dropFirst(start).prefix(end - start)) },
            chromosomeLength: Self.genome.count
        )
    }
}
