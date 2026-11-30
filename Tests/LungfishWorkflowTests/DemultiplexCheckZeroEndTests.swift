// DemultiplexCheckZeroEndTests.swift - An end whose Distance is 0 gets no look-ahead in the check of placed reads
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishWorkflow

/// Backlog zero lane W8-1, DEMUX-OFFSET-AHEAD-AT-A-ZERO-END (BIO-a L2). The check also fits every row out to 4 bases past
/// each distance (BIO-OFFSET-PAST-DISTANCE), and BIO ruled no look-ahead at 0/0 (DEMUX-OFFSET-PAST-DISTANCE-AT-ZERO): with no
/// N in a line, Cutadapt's rank by score is a rank by errors, and the look-ahead costs more right reads than it saves. On a
/// dual route at 5' 3 and 3' 0 the end at 0 still got it, so a read its own row fits flush at the 3' end went to Unassigned
/// when another row fit it a few bases in. An end whose Distance is 0 now gets none. No tool runs.
final class DemultiplexCheckZeroEndTests: XCTestCase {
    /// The dual lines a run writes for `rows` at 5' `five` and 3' `three`, `^N{a}F...BN{b}$` for every pair of offsets, the
    /// back as the read's last bases show it.
    static func dualLines(_ rows: [(name: String, front: String, back: String)], five: Int, three: Int) -> String {
        var text = ""
        for row in rows {
            for a in 0...five {
                for b in 0...three {
                    text += ">\(row.name)\n^\(a == 0 ? "" : "N{\(a)}")\(row.front)...\(row.back)\(b == 0 ? "" : "N{\(b)}")$\n"
                }
            }
        }
        return text
    }

    /// The 40 bases between the two barcodes of the made read.
    static let insert = "CTTGACCTAGTCATGGCATCAGTCCATGACTTGCAACTGT"

    /// Rows A (`TGGGCGAA`, back `GGAGTTAC`) and B (`TGGGCGAA`, back `AAGGAGTT`) at 5' 3 and 3' 0, error 0. The read ends
    /// `AAGGAGTTAC`: A fits it flush at the 3' end, and B's back sits 2 bases in, which only the look-ahead reaches. Before
    /// the row the check called it past the distance and sent it to Unassigned. It now stays in A.
    func testAReadItsOwnRowFitsFlushAtAZeroEndStaysInItsRow() throws {
        let lines = Self.dualLines([("A", "TGGGCGAA", "GGAGTTAC"), ("B", "TGGGCGAA", "AAGGAGTT")], five: 3, three: 0)
        let read = "TGGGCGAA" + Self.insert + "AAGGAGTTAC"
        XCTAssertEqual(try DemultiplexCheckIUPACFitTests.call(lines, read, errorRate: 0, indels: true), "A at 0")
    }

    /// The end above 0 keeps its look-ahead. Rows A and D (`CGAACTTG`, back `GGAGTTAC`) at 5' 3 and 3' 0: D's front sits
    /// 4 bases in, past the 5' Distance of 3 and within the 4 bases past it, so the read stays out of A as before.
    func testTheEndAboveZeroKeepsItsLookAhead() throws {
        let lines = Self.dualLines([("A", "TGGGCGAA", "GGAGTTAC"), ("D", "CGAACTTG", "GGAGTTAC")], five: 3, three: 0)
        let read = "TGGGCGAA" + Self.insert + "AAGGAGTTAC"
        XCTAssertEqual(try DemultiplexCheckIUPACFitTests.call(lines, read, errorRate: 0, indels: true), "past at 0")
    }

    /// With both ends above 0 the 3' end keeps its look-ahead too: at 5' 3 and 3' 1, B's back 2 bases in is 1 past the
    /// 3' Distance, so the read is past the distance as before.
    func testBothEndsAboveZeroKeepTheirLookAhead() throws {
        let lines = Self.dualLines([("A", "TGGGCGAA", "GGAGTTAC"), ("B", "TGGGCGAA", "AAGGAGTT")], five: 3, three: 1)
        let read = "TGGGCGAA" + Self.insert + "AAGGAGTTAC"
        XCTAssertEqual(try DemultiplexCheckIUPACFitTests.call(lines, read, errorRate: 0, indels: true), "past at 0")
    }
}
