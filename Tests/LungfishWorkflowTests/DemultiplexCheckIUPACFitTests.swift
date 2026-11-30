// DemultiplexCheckIUPACFitTests.swift - The check of placed reads matches a barcode's IUPAC letters as Cutadapt does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// Backlog zero lane W8-1, DEMUX-FIT-IUPAC-LETTERS (BIO-a L2). Cutadapt matches each IUPAC letter of an adapter as the set of
/// bases it stands for (adapter wildcards on, read wildcards off). The check of placed reads matched only N that way, so at a
/// distance above 0 a read that Cutadapt placed by a row holding such a letter could move to a row that fits it at more
/// errors. The fit, its indel form and the vote of the form now share one matcher (the vote's own pins are
/// `DemultiplexDualFormTests+IUPAC.swift`). No tool runs.
final class DemultiplexCheckIUPACFitTests: XCTestCase {
    /// The 5' lines a single-index run writes for `rows` at a 5' Distance of `distance`: `^X`, then `^N{a}X`.
    static func fivePrimeLines(_ rows: [(name: String, bases: String)], distance: Int) -> String {
        rows.flatMap { row in
            (0...distance).map { ">\(row.name)\n^\($0 == 0 ? "" : "N{\($0)}")\(row.bases)\n" }
        }.joined()
    }

    /// The check's call for `read`, as "<row> at <errors>", "none", "tied at <errors>" or "past at <errors>".
    static func call(_ lines: String, _ read: String, errorRate: Double, indels: Bool) throws -> String {
        let fit = try XCTUnwrap(AnchoredOffsetFit(adapterFASTA: lines, rowOf: { $0 }, errorRate: errorRate, indels: indels))
        var search = AnchoredOffsetFit.Search(fit)
        switch search.call(Array(read.utf8)) {
        case .none: return "none"
        case .one(let shape, let errors, _): return "\(fit.rows[fit.shapes[shape].row]) at \(errors)"
        case .tied(let errors): return "tied at \(errors)"
        case .pastTheDistance(let errors): return "past at \(errors)"
        }
    }

    /// Row P `ACGTRYAC` and row Q `ACGTACAG` at a 5' Distance of 1 and error 0.15, one error a barcode. The read starts
    /// `ACGTACAC`, which P fits with no error (R holds A, Y holds C) and Q with one, so Cutadapt places it in P. The check
    /// counted R and Y as two mismatches, so P did not fit and the read moved to Q.
    func testARowWithIUPACLettersKeepsTheReadCutadaptPlacedByThem() throws {
        let lines = Self.fivePrimeLines([("P", "ACGTRYAC"), ("Q", "ACGTACAG")], distance: 1)
        let read = "ACGTACAC" + "TGATCCTAGGCATTCAGCTA"
        for indels in [false, true] {
            XCTAssertEqual(try Self.call(lines, read, errorRate: 0.15, indels: indels), "P at 0", "indels \(indels)")
        }
    }

    /// The same rows, and a read `ACGTAACAC...` that P fits with one inserted base and its IUPAC letters, and that Q fits
    /// at no fewer than two errors. Only the fit with indels reaches it, so this pins that form.
    func testTheFitWithIndelsMatchesIUPACLettersToo() throws {
        let lines = Self.fivePrimeLines([("P", "ACGTRYAC"), ("Q", "ACGTACAG")], distance: 1)
        let read = "ACGTAACAC" + "TGATCCTAGGCATTCAGCTA"
        XCTAssertEqual(try Self.call(lines, read, errorRate: 0.15, indels: true), "P at 1")
        XCTAssertEqual(try Self.call(lines, read, errorRate: 0.15, indels: false), "none")
    }

    /// A read's own letter other than A, C, G or T matches no barcode letter but the same one, as Cutadapt reads a read with
    /// read wildcards off, and an N of the barcode still matches every base. Unchanged by the row.
    func testAReadsAmbiguityLetterIsStillAMismatchAndABarcodeNStillMatches() throws {
        let lines = Self.fivePrimeLines([("P", "ACGTRYAC")], distance: 1)
        XCTAssertEqual(try Self.call(lines, "ACGTRYAC" + "TGATCCTAGG", errorRate: 0, indels: false), "P at 0")
        XCTAssertEqual(try Self.call(lines, "ACGTNCAC" + "TGATCCTAGG", errorRate: 0, indels: false), "none")
        let wild = Self.fivePrimeLines([("W", "ACGTNNAC")], distance: 1)
        XCTAssertEqual(try Self.call(wild, "ACGTGTAC" + "TGATCCTAGG", errorRate: 0, indels: false), "W at 0")
    }
}
