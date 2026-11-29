// DemultiplexDualFormTests+IUPAC.swift - A barcode's IUPAC letters vote as the base sets Cutadapt matches
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W1-6, row DEMUX-FORM-VOTE-IUPAC (review DEMUX-DUAL-FORM-BIO section 5 item 1, S3). A Custom Definition may hold every
// IUPAC letter (`IlluminaBarcodeKits.swift:179`), and Cutadapt matches each letter of an adapter as the set of bases it
// stands for. The choice of form counted a base as a match only when it was the same letter or the barcode held an N, so
// an 8-base barcode with an R and a Y spent more than its budget of 1 substitution on its own letters, cast no vote, and
// the run read the column as written. These tests call the choice itself and start no Cutadapt run.

import XCTest
@testable import LungfishIO
@testable import LungfishWorkflow

extension DemultiplexDualFormTests {
    /// An 8-base first barcode with an R (A or G) and a Y (C or T), on reads in primer form that carry a base of each set
    /// there, casts 5 votes for the reverse complemented form at 0.15 and at 0. A read with a base outside both sets holds
    /// 2 substitutions and casts none at 0.15. At the base the reads inside the sets cast none.
    func testIUPACLettersOfTheFirstBarcodeMatchTheirBases() async throws {
        let first = "TGRGCYAA"
        for (readFirst, errorRate) in [("TGAGCCAA", 0.15), ("TGGGCTAA", 0.15), ("TGAGCTAA", 0.0)] {
            let choice = try await chooseOne(first: first, readFirst: readFirst, errorRate: errorRate)
            assertVotes(choice, placed: true, "\(readFirst) for \(first) at \(errorRate)")
        }
        let outside = try await chooseOne(first: first, readFirst: "TGCGCGAA", errorRate: 0.15)
        assertVotes(outside, placed: false, "C at the R and G at the Y of \(first) at 0.15")
    }

    /// A secondary sequence with an R and a Y, on reads in primer form whose ends carry the reverse complement of one of
    /// its readings: the reverse complement of the column keeps the sets (R and Y swap), so the 5 reads vote for the
    /// reverse complemented form. At the base they cast none.
    func testIUPACLettersOfTheSecondaryBarcodeMatchTheirBases() async throws {
        let row: Row = ("S", "TGGGCGAA", "AGRAGYTA")
        let choice = try await choose(
            [row], forwardReads(row, count: 5, readEnd: Self.rc("AGGAGTTA")), errorRate: 0.15,
            kitRows: [("S", "TGGGCGAA", "AGGAGTTA")]
        )
        assertVotes(choice, placed: true, "AGGAGTTA for AGRAGYTA at 0.15")
    }

    /// The table spells each of the 15 IUPAC codes as the bases it stands for, and every other byte holds none. The votes and
    /// the offset-shift fit share this table, and the tests above reach only R and Y, N being short-cut before it (W1-6 review SF-1).
    func testIUPACBaseSetsOfAllFifteenCodes() {
        let expected: [(code: Character, bases: String)] = [
            ("A", "A"), ("C", "C"), ("G", "G"), ("T", "T"), ("R", "AG"), ("Y", "CT"), ("S", "CG"), ("W", "AT"),
            ("K", "GT"), ("M", "AC"), ("B", "CGT"), ("D", "AGT"), ("H", "ACT"), ("V", "ACG"), ("N", "ACGT"),
        ]
        let table = DemultiplexingPipeline.iupacBaseSets
        XCTAssertEqual(table.count, 256)
        for (code, bases) in expected {
            let set = table[Int(code.asciiValue!)]
            var spelled = ""
            for (offset, base) in "ACGT".enumerated() where set & UInt8(1 << offset) != 0 { spelled.append(base) }
            XCTAssertEqual(spelled, bases, "code \(code)")
        }
        XCTAssertEqual(table.filter { $0 != 0 }.count, 15, "lowercase, U, X and every other byte match nothing")
    }
}
