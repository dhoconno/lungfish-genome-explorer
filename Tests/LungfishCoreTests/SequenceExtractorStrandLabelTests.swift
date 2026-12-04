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

    /// `complement(join(16..20,1..5))` on a circular sequence, joined and not turned, follows the plus strand
    /// across the origin: 16..20, then 1..5 (Codex review of STR, item 1).
    func testAJoinedMinusFeatureAcrossTheOriginNotTurnedKeepsItsStoredOrder() throws {
        let sequence = "ATAATCCCCCCCCCCATGGC"
        let annotation = SequenceAnnotation(
            type: .mRNA, name: "wrapM", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 15, end: 20), AnnotationInterval(start: 0, end: 5)], strand: .reverse,
            // The location text the GenBank reader keeps, which sets the reading order (docs/formats/genbank-locations.md).
            qualifiers: ["_lf_raw_genbank_location": AnnotationQualifier("complement(join(16..20,1..5))")]
        )
        XCTAssertTrue(annotation.isOriginSpanning)
        let result = try SequenceExtractor.extract(
            request: ExtractionRequest(source: .annotation(annotation), reverseComplement: false, concatenateExons: true),
            sequenceProvider: { _, start, end in String(sequence.dropFirst(start).prefix(end - start)) },
            chromosomeLength: sequence.count
        )
        XCTAssertEqual(result.nucleotideSequence, "ATGGC" + "ATAAT", "16..20 then 1..5, as the plus strand reads across the origin")
        XCTAssertTrue(result.fastaHeader.contains("[strand: -] [plus-strand bases]"), result.fastaHeader)
    }

    /// A plus feature of two parts, joined and turned, is the reverse complement of the join, RC(B) then RC(A),
    /// and its bases read on the minus strand, not in feature orientation (Codex review of STR, item 2).
    func testAJoinedPlusFeatureTurnedIsTheReverseComplementOfTheJoin() throws {
        let result = try joined(reverseComplement: true, strand: .forward)
        XCTAssertEqual(result.nucleotideSequence, "AACGT" + "TTGCA", "RC(B) then RC(A)")
        XCTAssertEqual(
            result.fastaHeader,
            "GENEJ [chrT:101-205, 1-based] [mRNA] [strand: +] [minus-strand bases] [reverse complement] [exons concatenated] [10 bp]"
        )
    }

    func testAPlusFeatureTurnedSaysItsBasesReadAsTheMinusStrand() throws {
        XCTAssertEqual(
            try header(strand: .forward, reverseComplement: true),
            "GENEB [chrT:1001-1400, 1-based] [gene] [strand: +] [minus-strand bases] [reverse complement] [400 bp]"
        )
    }

    /// The protein follows the CDS strand whatever the bases do, so its header carries no tag of nucleotide
    /// orientation, and one CDS gives one protein header with Reverse complement on or off (Codex review of STR,
    /// item 3, and docs/formats/genbank-locations.md, X1-3).
    func testTheProteinHeaderCarriesNoStrandOfBasesTag() throws {
        for (strand, reverseComplement) in [(Strand.reverse, false), (.reverse, true), (.forward, false), (.forward, true)] {
            let annotation = SequenceAnnotation(
                type: .cds, name: "CDSB", chromosome: "chrT", start: 1000, end: 1030, strand: strand
            )
            let result = try SequenceExtractor.extract(
                request: ExtractionRequest(source: .annotation(annotation), reverseComplement: reverseComplement),
                sequenceProvider: { _, start, end in String(Self.genome.dropFirst(start).prefix(end - start)) },
                chromosomeLength: Self.genome.count
            )
            let fasta = try XCTUnwrap(SequenceExtractor.formatProteinFASTA(result))
            let header = try XCTUnwrap(fasta.split(separator: "\n").first.map(String.init))
            XCTAssertEqual(
                // No nucleotide length either, since it counts flanks and introns (TRANSLATION-HEADER-NUCLEOTIDE-TAGS).
                header, ">CDSB [chrT:1001-1030, 1-based] [CDS] [strand: \(strand.rawValue)] [protein]",
                "strand \(strand.rawValue), reverse complement \(reverseComplement)"
            )
        }
    }

    private func joined(reverseComplement: Bool, strand: Strand = .reverse) throws -> ExtractionResult {
        let annotation = SequenceAnnotation(
            type: .mRNA, name: "GENEJ", chromosome: "chrT",
            intervals: [AnnotationInterval(start: 100, end: 105), AnnotationInterval(start: 200, end: 205)],
            strand: strand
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
