// CopyProteinExtractionTests.swift - Copy Protein of a CDS whose parts lie on both strands
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO

/// EMS SF2. The Extract Sequence sheet sends its flanks and Concatenate Exons with Copy Protein, but the protein is read
/// from the CDS alone and takes neither. A flank on a CDS whose parts lie on both strands, or Concatenate Exons off on
/// it, made the extractor refuse where the build before EXTRACT-MIXED-STRAND-FLANKS-PLUS and EXTRACT-NO-SPAN-REFUSAL
/// copied the right protein. Copy Protein copies the protein the CDS gives with both flanks 0 and Concatenate Exons on.
final class CopyProteinExtractionTests: XCTestCase {
    /// The 100-base record of `GenBankLocationExtractionRefusalTests`.
    private static let sequence = "ACGGATCCTTAGCATGCAAGTCCGATTGCA" + "TTGACCTAGGTACCGAATTCGGCCATGGCA"
        + "GTCAAGCTTGCATGCCTGCAGGTCGACTCT" + "AGAGGATCCC"

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("copy-protein-extraction-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// `join(complement(1..12),20..31)` with a 5' flank of 5 copies the protein it copies with both flanks 0: RC(1..12)
    /// then 20..31, CTA AGG ATC CGT GTC CGA TTG CAT.
    func testCopyProteinOfAMixedStrandCDSIgnoresFlanks() throws {
        let cds = try readCDS("join(complement(1..12),20..31)")
        XCTAssertEqual(cds.intervals.map(\.strand), [.reverse, .forward])
        let noFlanks = try copyProtein(cds, flank5: 0, concatenate: true)
        XCTAssertEqual(noFlanks.split(separator: "\n").dropFirst().joined(), "LRIRVRLH")
        XCTAssertEqual(try copyProtein(cds, flank5: 5, concatenate: true), noFlanks)
    }

    /// With Concatenate Exons off the same CDS has no single span, and Copy Protein still copies its protein.
    func testCopyProteinOfAMixedStrandCDSIgnoresConcatenateExonsOff() throws {
        let cds = try readCDS("join(complement(1..12),20..31)")
        let noFlanks = try copyProtein(cds, flank5: 0, concatenate: true)
        XCTAssertEqual(try copyProtein(cds, flank5: 0, concatenate: false), noFlanks)
        XCTAssertEqual(try copyProtein(cds, flank5: 5, concatenate: false), noFlanks)
    }

    /// A one-strand CDS whose parts go back, `join(25..36,1..9)`, refuses a flank with Concatenate Exons on
    /// (EXTRACT-OUT-OF-ORDER-FLANKS-BOX). Copy Protein with a 5' flank of 5 still copies the protein of both flanks 0.
    func testCopyProteinOfACDSWhosePartsGoBackIgnoresFlanks() throws {
        let cds = try readCDS("join(25..36,1..9)")
        let noFlanks = try copyProtein(cds, flank5: 0, concatenate: true)
        XCTAssertEqual(noFlanks.split(separator: "\n").dropFirst().joined(), "IALTTDP")
        XCTAssertEqual(try copyProtein(cds, flank5: 5, concatenate: true), noFlanks)
    }

    /// Copy as FASTA of the same CDS still refuses a flank and Concatenate Exons off, since its bases would be wrong.
    func testCopyAsFASTAOfAMixedStrandCDSStillRefuses() throws {
        let cds = try readCDS("join(complement(1..12),20..31)")
        for (flank5, concatenate, refusal) in [(5, true, "mixedStrandFlanks"), (0, false, "noSingleSpan(feature: \"rps12\")")] {
            XCTAssertThrowsError(
                try extract(cds, mode: .clipboardNucleotide, flank5: flank5, concatenate: concatenate)
            ) { error in
                XCTAssertEqual(String(describing: error), refusal)
            }
        }
    }

    // MARK: - Helpers

    /// The protein FASTA the sheet's Copy Protein puts on the clipboard.
    private func copyProtein(_ cds: SequenceAnnotation, flank5: Int, concatenate: Bool) throws -> String {
        let result = try extract(cds, mode: .clipboardProtein, flank5: flank5, concatenate: concatenate)
        return try XCTUnwrap(SequenceExtractor.formatProteinFASTA(result))
    }

    private func extract(
        _ cds: SequenceAnnotation, mode: ExtractionOutputMode, flank5: Int, concatenate: Bool
    ) throws -> LungfishCore.ExtractionResult {
        let request = ExtractionRequest(source: .annotation(cds), flank5Prime: flank5, concatenateExons: concatenate)
        return try mode.extract(
            request: request,
            sequenceProvider: { _, start, end in
                guard start >= 0, start <= end, end <= Self.sequence.count else { return nil }
                return String(Self.sequence.dropFirst(start).prefix(end - start))
            },
            chromosomeLength: Self.sequence.count
        )
    }

    /// Reads the CDS of a linear GenBank record of `sequence` whose location is `location`.
    private func readCDS(_ location: String) throws -> SequenceAnnotation {
        let lines = [
            "LOCUS       LIN                    \(Self.sequence.count) bp    DNA     linear   UNK 01-JAN-2024",
            "DEFINITION  Copy Protein fixture.",
            "ACCESSION   LIN",
            "VERSION     LIN.1",
            "FEATURES             Location/Qualifiers",
            "     source          1..\(Self.sequence.count)",
            "                     /organism=\"synthetic construct\"",
            "     CDS             " + location,
            "                     /gene=\"rps12\"",
            "ORIGIN",
            "        1 \(Self.sequence.lowercased())",
            "//",
            "",
        ]
        let url = folder.appendingPathComponent("\(UUID().uuidString).gb")
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let record = try XCTUnwrap(try GenBankReader(url: url).readAllSync().first)
        return try XCTUnwrap(record.annotations.first { $0.type == .cds })
    }
}
