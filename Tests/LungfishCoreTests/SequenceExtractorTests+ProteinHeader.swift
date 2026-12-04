// SequenceExtractorTests+ProteinHeader.swift - One CDS gives one protein header whatever the nucleotide settings
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore

/// Row TRANSLATION-HEADER-NUCLEOTIDE-TAGS. The protein is read from the CDS's coding bases alone, so Concatenate
/// Exons and a flank, which change only the nucleotide record, leave the protein header as it is. Before the fix the
/// protein header kept `[exons concatenated]`, the nucleotide length `[<n> bp]` (flanks and introns included) and
/// the flanked span. This extension has its own file because `SequenceExtractorTests.swift` is near its 800 line limit.
extension SequenceExtractorTests {

    /// The protein header of a two-exon CDS, 101..112 and 151..162 (1-based), on a 300 base linear record.
    private func twoExonProteinHeader(concatenateExons: Bool, flank: Int) throws -> String {
        let genome = String(repeating: "ATGGCTAAACGT", count: 25)
        let cds = SequenceAnnotation(
            type: .cds, name: "CDS2", chromosome: "chr1",
            intervals: [AnnotationInterval(start: 100, end: 112), AnnotationInterval(start: 150, end: 162)],
            strand: .forward
        )
        let result = try SequenceExtractor.extract(
            request: ExtractionRequest(
                source: .annotation(cds), flank5Prime: flank, flank3Prime: flank, concatenateExons: concatenateExons
            ),
            sequenceProvider: { _, start, end in String(genome.dropFirst(start).prefix(end - start)) },
            chromosomeLength: genome.count
        )
        let fasta = try XCTUnwrap(SequenceExtractor.formatProteinFASTA(result))
        return try XCTUnwrap(fasta.split(separator: "\n").first.map(String.init))
    }

    func testOneTwoExonCDSGivesOneProteinHeaderWithConcatenateOnOffAndAFlank() throws {
        let headers = [
            try twoExonProteinHeader(concatenateExons: true, flank: 0),
            try twoExonProteinHeader(concatenateExons: false, flank: 0),
            try twoExonProteinHeader(concatenateExons: true, flank: 50),
        ]
        XCTAssertEqual(
            headers,
            Array(repeating: ">CDS2 [chr1:101-162, 1-based] [CDS] [strand: +] [protein]", count: 3),
            "Concatenate on, Concatenate off, and a 50 bp flank on each side"
        )
    }
}
