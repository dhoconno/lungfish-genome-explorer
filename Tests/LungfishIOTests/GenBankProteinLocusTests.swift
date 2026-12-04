// GenBankProteinLocusTests.swift - A protein record's LOCUS line says aa, and the reader takes aa as protein
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row GENBANK-PROTEIN-LOCUS-AA (backlog-zero 2026-11-29, lane W3B-5). A GenPept LOCUS line gives the length in aa and
// leaves the molecule columns 45-53 blank. The reader skipped aa and kept its default of DNA, so a GenPept record read
// back as DNA, or failed on its first amino acid that is not a DNA code. The writer printed `bp` and the molecule type
// `AA`, a line Biopython 1.88 refuses. These tests pin both halves against one NCBI GenPept line.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO

final class GenBankProteinLocusTests: XCTestCase {
    /// A GenPept LOCUS line in NCBI's columns: the length ends in column 40, `aa` is in 42-43, columns 45-53 are blank,
    /// the topology starts in 56, the division in 65 and the date in 69.
    static let genPeptLocus = "LOCUS       XP_000001                120 aa            linear   PRI 01-JAN-2020"

    /// 120 residues, with E, P and Q, which are not DNA codes.
    static let residues = String(repeating: "MEEPQSDPSV", count: 12)

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("genbank-protein-locus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// The reader takes a bare `aa` as protein, for a record with its residues and for one with no ORIGIN.
    func testAGenPeptLocusLineWithABareAaReadsAsProtein() throws {
        let withResidues = [Self.genPeptLocus, "DEFINITION  a test protein.", "ORIGIN      "]
            + Self.originLines(Self.residues) + ["//", ""]
        let withoutResidues = [Self.genPeptLocus, "DEFINITION  a test protein.", "//", ""]
        for (name, lines) in [("residues", withResidues), ("no-origin", withoutResidues)] {
            let url = folder.appendingPathComponent("\(name).gp")
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            let record = try XCTUnwrap(GenBankReader(url: url).readAllSync().first, name)
            XCTAssertEqual(record.locus.moleculeType, .protein, name)
            XCTAssertEqual(record.sequence.alphabet, .protein, name)
            XCTAssertEqual(record.locus.length, 120, name)
            XCTAssertEqual(record.locus.topology, .linear, name)
            XCTAssertEqual(record.locus.division, "PRI", name)
            XCTAssertEqual(record.locus.date, "01-JAN-2020", name)
        }
    }

    /// The writer prints a protein record's LOCUS line in `aa` with blank molecule columns, never `bp` or `AA`. A
    /// dated line is the GenPept line itself, and it reads back as protein.
    func testAProteinRecordsLocusLineSaysAaAndNoBp() throws {
        let dated = LocusInfo(
            name: "XP_000001", length: 120, moleculeType: .protein, topology: .linear, division: "PRI", date: "01-JAN-2020"
        )
        let undated = LocusInfo(name: "XP_000001", length: 120, moleculeType: .protein, topology: .linear)
        for locus in [dated, undated] {
            let line = try locusLine(locus)
            XCTAssertTrue(line.contains(" aa "), line)
            XCTAssertFalse(line.contains("bp"), line)
            XCTAssertFalse(line.contains("AA"), line)
        }
        XCTAssertEqual(try locusLine(dated), Self.genPeptLocus)

        let url = folder.appendingPathComponent("written.gp")
        try GenBankWriter(url: url).write([try record(dated)])
        let read = try XCTUnwrap(GenBankReader(url: url).readAllSync().first)
        XCTAssertEqual(read.locus.moleculeType, .protein)
        XCTAssertEqual(read.sequence.asString(), Self.residues)
    }

    // MARK: - Helpers

    /// ORIGIN lines as GenBank writes them: a right-aligned position, then up to six blocks of ten residues.
    private static func originLines(_ residues: String) -> [String] {
        let characters = Array(residues.lowercased())
        return stride(from: 0, to: characters.count, by: 60).map { start in
            let blocks = stride(from: start, to: min(start + 60, characters.count), by: 10).map {
                String(characters[$0..<min($0 + 10, characters.count)])
            }
            let position = String(start + 1)
            return String(repeating: " ", count: 9 - position.count) + position + " " + blocks.joined(separator: " ")
        }
    }

    private func record(_ locus: LocusInfo) throws -> GenBankRecord {
        GenBankRecord(
            sequence: try Sequence(name: locus.name, alphabet: .protein, bases: Self.residues), annotations: [], locus: locus
        )
    }

    private func locusLine(_ locus: LocusInfo) throws -> String {
        let text = GenBankWriter(url: URL(fileURLWithPath: "/dev/null")).format(try record(locus))
        return try XCTUnwrap(text.components(separatedBy: "\n").first)
    }
}
