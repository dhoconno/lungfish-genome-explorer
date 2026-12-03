// GenBankLocusColumnsTests.swift - GenBankWriter puts a dated LOCUS line in NCBI's columns
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row GENBANK-LOCUS-LENGTH-COLUMN (backlog-zero 2026-11-29, lane X8-8). The GenBank release notes fix the columns of
// a LOCUS line. The name sits in 13-28, the length ends in column 40, " bp" is 41-43, the molecule type starts in 48,
// the topology in 56, the division in 65 and the date in 69. LGE's line put the length one column left of that, so
// Biopython read a line that carried a date through its space-separated fallback and lost the topology. A line with no
// date keeps its layout, since the MHC files written through this method carry none and D6 holds their bytes.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO

final class GenBankLocusColumnsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("genbank-locus-columns-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// An NCBI line such as `LOCUS       U49845                  5028 bp    DNA     linear   PLN 21-JUN-1999`, checked
    /// column by column against the table of the release notes.
    func testADatedLineHasTheColumnsOfAnNCBIRecord() throws {
        let line = try locusLine(LocusInfo(
            name: "U49845", length: 5028, moleculeType: .dna, topology: .linear, division: "PLN", date: "21-JUN-1999"
        ))
        XCTAssertEqual(Self.columns(line, 1, 5), "LOCUS", line)
        XCTAssertEqual(Self.columns(line, 13, 28), "U49845          ", line)
        XCTAssertEqual(Self.columns(line, 30, 40), "       5028", line)
        XCTAssertEqual(Self.columns(line, 41, 43), " bp", line)
        XCTAssertEqual(Self.columns(line, 45, 47), "   ", line)
        XCTAssertEqual(Self.columns(line, 48, 53), "DNA   ", line)
        XCTAssertEqual(Self.columns(line, 56, 63), "linear  ", line)
        XCTAssertEqual(Self.columns(line, 65, 67), "PLN", line)
        XCTAssertEqual(Self.columns(line, 69, 79), "21-JUN-1999", line)
        XCTAssertEqual(line.count, 79, line)
    }

    /// LGE's own records have no division, so its field stays blank and the date keeps its column.
    func testACircularRNALineWithNoDivisionKeepsTheDateInItsColumns() throws {
        let line = try locusLine(LocusInfo(
            name: "chr1", length: 100, moleculeType: .rna, topology: .circular, division: nil, date: "01-JAN-2026"
        ))
        XCTAssertEqual(Self.columns(line, 30, 43), "        100 bp", line)
        XCTAssertEqual(Self.columns(line, 48, 53), "RNA   ", line)
        XCTAssertEqual(Self.columns(line, 56, 63), "circular", line)
        XCTAssertEqual(Self.columns(line, 65, 67), "   ", line)
        XCTAssertEqual(Self.columns(line, 69, 79), "01-JAN-2026", line)
        XCTAssertEqual(line.count, 79, line)
    }

    /// The reader finds every field of the new line again, for a short name and for one past the name field.
    func testTheNewLineReadsBackAsTheSameLocus() throws {
        let locuses = [
            LocusInfo(name: "U49845", length: 5028, moleculeType: .dna, topology: .linear, division: "PLN", date: "21-JUN-1999"),
            LocusInfo(name: "chr1", length: 100, moleculeType: .mrna, topology: .circular, division: nil, date: "01-JAN-2026"),
            LocusInfo(
                name: "11111111-1111-4111-8111-111111111111", length: 100, moleculeType: .dna, topology: .linear,
                division: nil, date: "01-JAN-2026"
            ),
        ]
        for locus in locuses {
            let url = folder.appendingPathComponent("\(locus.name).gb")
            let record = GenBankRecord(
                sequence: try Sequence(name: locus.name, alphabet: .dna, bases: "ACGT"), annotations: [], locus: locus
            )
            try GenBankWriter(url: url).write([record])
            let read = try XCTUnwrap(GenBankReader(url: url).readAllSync().first?.locus)
            XCTAssertEqual(read.name, locus.name)
            XCTAssertEqual(read.length, locus.length)
            XCTAssertEqual(read.moleculeType, locus.moleculeType)
            XCTAssertEqual(read.topology, locus.topology)
            XCTAssertEqual(read.division, locus.division)
            XCTAssertEqual(read.date, locus.date)
        }
    }

    // MARK: - Helpers

    /// The columns `first` to `last` of `line`, counted from 1 as the release notes count them.
    private static func columns(_ line: String, _ first: Int, _ last: Int) -> String {
        let characters = Array(line)
        guard first <= characters.count else { return "" }
        return String(characters[(first - 1)..<min(last, characters.count)])
    }

    private func locusLine(_ locus: LocusInfo) throws -> String {
        let record = GenBankRecord(
            sequence: try Sequence(name: locus.name, alphabet: .dna, bases: "ACGT"), annotations: [], locus: locus
        )
        let text = GenBankWriter(url: URL(fileURLWithPath: "/dev/null")).format(record)
        return try XCTUnwrap(text.components(separatedBy: "\n").first)
    }
}
