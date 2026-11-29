// GenBankLocusNameProbeTests.swift - Probe V row GENBANK-LOCUS-NAME-CUT-16
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Probe V (backlog-zero 2026-11-29), row GENBANK-LOCUS-NAME-CUT-16 (S1?). Every GenBank export route writes the
// sequence's name as the LOCUS name and no ACCESSION (`SequenceExportStaging.swift:192-198`,
// `ConvertCommand.swift:224-232`, `BuiltInFormats.swift:153-160`), and the writer pads the name to 16 characters with
// `padding(toLength:)`, which cuts a longer one (`GenBankReader.swift:1377`). The BIO ruling (SCR2 rulings/BIO-c.md,
// L2): a longer name runs past the column with one space before the length, as Biopython writes it, and LGE's reader,
// which splits the LOCUS line on spaces (`GenBankReader.swift:620-627`), reads it back whole.
//
// Red at the base, where both influenza segment names come back as `A_California_07_`, one name for two records.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO

final class GenBankLocusNameProbeTests: XCTestCase {
    func testTwoNamesThatShareSixteenCharactersRoundTripWholeAndApart() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("genbank-locus-probe-\(UUID().uuidString).gb")
        defer { try? FileManager.default.removeItem(at: url) }
        let names = ["A_California_07_2009_PB2", "A_California_07_2009_PB1"]
        let records = try names.enumerated().map { index, name in
            let bases = index == 0 ? "ACGTACGTAC" : "GGGGCCCCAA"
            return GenBankRecord(
                sequence: try Sequence(name: name, alphabet: .dna, bases: bases),
                annotations: [
                    SequenceAnnotation(
                        type: .cds, name: "cds\(index + 1)", start: 0, end: 9, strand: .forward,
                        qualifiers: ["gene": AnnotationQualifier("gene\(index + 1)")]
                    ),
                ],
                // As the export routes build it: the sequence's name, no accession.
                locus: LocusInfo(name: name, length: bases.count, moleculeType: .dna, topology: .linear),
                definition: name,
                accession: nil,
                version: nil
            )
        }
        try GenBankWriter(url: url).write(records)
        let text = try String(contentsOf: url, encoding: .utf8)
        let locusLines = text.split(separator: "\n").filter { $0.hasPrefix("LOCUS") }.map(String.init)

        let read = try GenBankReader(url: url).readAllSync()
        XCTAssertEqual(read.map(\.sequence.name), names, "LOCUS lines written: \(locusLines)")
        XCTAssertEqual(read.map(\.locus.name), names)
        XCTAssertEqual(Set(read.map(\.sequence.name)).count, 2, "two records keep two names")
        XCTAssertEqual(read.map(\.sequence.length), [10, 10])
        XCTAssertEqual(
            read.map { $0.annotations.map { $0.qualifier("gene") ?? "-" } }, [["gene1"], ["gene2"]],
            "each record keeps its own feature"
        )
    }
}
