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
}
