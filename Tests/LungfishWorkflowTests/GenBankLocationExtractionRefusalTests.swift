// GenBankLocationExtractionRefusalTests.swift - features the extractor refuses rather than read wrong bases
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCore
@testable import LungfishIO

/// The extractions `docs/formats/genbank-locations.md` (Extraction) refuses with words, each read from a GenBank
/// record so the parts carry the reader's strands and reading order.
///
/// EXTRACT-MIXED-STRAND-FLANKS-PLUS (W3-BIO-A): a feature whose parts lie on both strands has no single upstream or
/// downstream side, so a flank on it is refused. Before the fix the flanks sat at the edges of the box from the
/// lowest to the highest coordinate, so a flank could be the wrong bases, or no bases, with no words.
final class GenBankLocationExtractionRefusalTests: XCTestCase {
    /// A 100-base record whose short parts differ from their reverse complements.
    private static let sequence = "ACGGATCCTTAGCATGCAAGTCCGATTGCA" + "TTGACCTAGGTACCGAATTCGGCCATGGCA"
        + "GTCAAGCTTGCATGCCTGCAGGTCGACTCT" + "AGAGGATCCC"

    private static let mixedStrandFlankWords = "This feature's parts are on both strands, so it has no single upstream or "
        + "downstream side for a flank. Set both flanks to 0 to extract its parts, or extract each part with its own flanks."

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("genbank-location-refusal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - EXTRACT-MIXED-STRAND-FLANKS-PLUS

    /// The probe: `join(complement(1..10),20..30)` on a linear record, Concatenate Exons on, a 5' flank of 5. Its 5'
    /// end is base 10 on the minus strand, so no box edge is its upstream side. Either flank, turned or not, refuses.
    /// `join(complement(11..20),30..40)` is the same feature away from the record's start, where the base build read
    /// bases 6..10, beside the minus part's 3' end, as its 5' flank.
    func testAFlankOnAMixedStrandFeatureIsRefusedWithWords() throws {
        let feature = try readFeature("join(complement(1..10),20..30)", circular: false)
        XCTAssertEqual(feature.intervals.map(\.strand), [.reverse, .forward])
        let inner = try readFeature("join(complement(11..20),30..40)", circular: false)
        let cases = [(feature, 5, 0, false), (feature, 5, 0, true), (feature, 0, 5, false), (feature, 2, 3, true), (inner, 5, 0, false)]
        for (feature, flank5, flank3, turned) in cases {
            let label = "\(feature.intervals.map { "\($0.start + 1)..\($0.end)" }) 5' flank \(flank5), 3' flank \(flank3), "
                + "reverse complement \(turned)"
            do {
                let bases = try extract(feature, flank5: flank5, flank3: flank3, reverseComplement: turned, concatenate: true)
                XCTFail("\(label): returned \(bases) (\(bases.count) bases) with no words")
            } catch {
                XCTAssertEqual(String(describing: error), "mixedStrandFlanks", label)
                XCTAssertEqual(error.localizedDescription, Self.mixedStrandFlankWords, label)
            }
        }
    }

    /// With both flanks 0 the mixed-strand feature extracts as it did: RC(1..10) then 20..30, and the reverse
    /// complement of that with Reverse complement on.
    func testAMixedStrandFeatureWithNoFlanksExtractsItsPartsAsBefore() throws {
        let feature = try readFeature("join(complement(1..10),20..30)", circular: false)
        XCTAssertEqual(
            try extract(feature, flank5: 0, flank3: 0, reverseComplement: false, concatenate: true), "AAGGATCCGTGTCCGATTGCA"
        )
        XCTAssertEqual(
            try extract(feature, flank5: 0, flank3: 0, reverseComplement: true, concatenate: true), "TGCAATCGGACACGGATCCTT"
        )
    }

    // MARK: - Helpers

    private func extract(
        _ feature: SequenceAnnotation, flank5: Int, flank3: Int, reverseComplement: Bool, concatenate: Bool,
        circular: Bool = false
    ) throws -> String {
        let request = ExtractionRequest(
            source: .annotation(feature), flank5Prime: flank5, flank3Prime: flank3,
            reverseComplement: reverseComplement, concatenateExons: concatenate, isCircular: circular
        )
        return try SequenceExtractor.extract(
            request: request,
            sequenceProvider: { _, start, end in
                guard start >= 0, start <= end, end <= Self.sequence.count else { return nil }
                return String(Self.sequence.dropFirst(start).prefix(end - start))
            },
            chromosomeLength: Self.sequence.count
        ).nucleotideSequence
    }

    /// Reads the one feature of a GenBank record of `sequence` whose location is `location`.
    private func readFeature(_ location: String, circular: Bool) throws -> SequenceAnnotation {
        let name = circular ? "CIRC" : "LIN"
        let topology = circular ? "circular" : "linear  "
        let lines = [
            "LOCUS       \(name)                    \(Self.sequence.count) bp    DNA     \(topology) UNK 01-JAN-2024",
            "DEFINITION  Extraction refusal fixture.",
            "ACCESSION   \(name)",
            "VERSION     \(name).1",
            "FEATURES             Location/Qualifiers",
            "     source          1..\(Self.sequence.count)",
            "                     /organism=\"synthetic construct\"",
            "     gene            " + location,
            "                     /gene=\"rps12\"",
            "ORIGIN",
            "        1 \(Self.sequence.lowercased())",
            "//",
            "",
        ]
        let url = folder.appendingPathComponent("\(UUID().uuidString).gb")
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let record = try XCTUnwrap(try GenBankReader(url: url).readAllSync().first)
        XCTAssertEqual(record.locus.topology, circular ? .circular : .linear)
        return try XCTUnwrap(record.annotations.first { $0.type != .source })
    }
}
