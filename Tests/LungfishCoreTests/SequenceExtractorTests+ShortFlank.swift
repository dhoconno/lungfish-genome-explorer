// SequenceExtractorTests+ShortFlank.swift - A flank cut short is named in the header
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// Row EXTRACT-SHORT-FLANK-NOT-NAMED. "A flank shortened either way is named in the header"
/// (`docs/formats/genbank-locations.md`, Flanks): by a linear record's end, or on a circular record where the flank
/// would reach the feature's own span. The tag names the flank in feature orientation, so a reader never takes a cut
/// flank for the whole one. This extension has its own file because `SequenceExtractorTests.swift` is near its
/// 800 line limit.
extension SequenceExtractorTests {

    /// A feature at 10..20 (1-based) of a 200 base record, turned when it is on the minus strand.
    private func nearStartResult(
        type: AnnotationType = .gene, strand: Strand, flank5Prime: Int, flank3Prime: Int, circular: Bool = false,
        length: Int = 200
    ) throws -> ExtractionResult {
        let genome = String(String(repeating: "ATGGCTAAACGT", count: 20).prefix(length))
        let feature = SequenceAnnotation(type: type, name: "NEAR", chromosome: "chr1", start: 9, end: 20, strand: strand)
        return try SequenceExtractor.extract(
            request: ExtractionRequest(
                source: .annotation(feature), flank5Prime: flank5Prime, flank3Prime: flank3Prime,
                reverseComplement: strand == .reverse, isCircular: circular
            ),
            sequenceProvider: { _, start, end in String(genome.dropFirst(start).prefix(end - start)) },
            chromosomeLength: genome.count
        )
    }

    func testAForwardFeatureNearALinearStartNamesItsShort5PrimeFlank() throws {
        let result = try nearStartResult(strand: .forward, flank5Prime: 500, flank3Prime: 0)
        XCTAssertEqual(result.nucleotideSequence.count, 20, "9 flank bases and the feature's 11")
        XCTAssertEqual(
            result.fastaHeader, "NEAR [chr1:1-20, 1-based] [gene] [strand: +] [5' flank 9 of 500 bp] [20 bp]"
        )
    }

    /// The minus twin: the record's start sits on the feature's 3' side, so it cuts the 3' flank.
    func testAMinusFeatureNearALinearStartNamesItsShort3PrimeFlank() throws {
        let result = try nearStartResult(strand: .reverse, flank5Prime: 0, flank3Prime: 500)
        XCTAssertEqual(
            result.fastaHeader,
            "NEAR [chr1:1-20, 1-based] [gene] [strand: -] [reverse complement] [feature orientation] [3' flank 9 of 500 bp] [20 bp]"
        )
    }

    /// A flank taken whole adds no tag, so every header of today that took its flanks whole stays as it was.
    func testAFlankTakenWholeAddsNoTag() throws {
        let result = try nearStartResult(strand: .forward, flank5Prime: 5, flank3Prime: 10)
        XCTAssertEqual(result.fastaHeader, "NEAR [chr1:5-30, 1-based] [gene] [strand: +] [26 bp]")
    }

    /// On a 30 base circular record the 5' flank of an 11 base feature stops at 19, where it would reach the span.
    func testACircularFlankStoppedAtTheFeaturesSpanIsNamed() throws {
        let result = try nearStartResult(strand: .forward, flank5Prime: 500, flank3Prime: 0, circular: true, length: 30)
        XCTAssertEqual(result.nucleotideSequence.count, 30)
        XCTAssertTrue(result.fastaHeader.contains("[5' flank 19 of 500 bp]"), result.fastaHeader)
    }

    /// The protein never holds a flank, so its header carries no flank tag.
    func testTheProteinHeaderCarriesNoFlankTag() throws {
        let result = try nearStartResult(type: .cds, strand: .forward, flank5Prime: 500, flank3Prime: 0)
        let fasta = try XCTUnwrap(SequenceExtractor.formatProteinFASTA(result))
        let header = try XCTUnwrap(fasta.split(separator: "\n").first.map(String.init))
        XCTAssertEqual(header, ">NEAR [chr1:10-20, 1-based] [CDS] [strand: +] [protein]")
    }
}
