// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import LungfishIO
import XCTest

final class PanCohortSiteTests: XCTestCase {
    private func site(_ format: String, _ samples: [String], alt: String = "A,T") throws -> PanCohort.Site {
        let row = "chr7\t2026\tsite7\tC\t\(alt)\t60\tPASS\tPS=parent;LV=1\t\(format)\t"
            + samples.joined(separator: "\t")
        return try PanCohort.Site(line: row, ordinal: 8, sampleCount: samples.count)
    }

    func testPreservesOrderPloidyAndIndividualPhaseSeparators() throws {
        let raw = ["0", "1", "0/0", "2|1", "0|1/2", "|1|0|2|2", ".", "./.", ".|.", "./2", "1|.", "0/."]
        let row = try site("GT", raw)
        XCTAssertEqual(row.id, 8)
        XCTAssertEqual(row.pos, 2026)
        XCTAssertEqual(row.name, "site7")
        XCTAssertEqual(row.ref, "C")
        XCTAssertEqual(row.alt, "A,T")
        XCTAssertEqual(row.filter, "PASS")
        XCTAssertEqual(row.info, "PS=parent;LV=1")
        XCTAssertEqual(row.calls.map(\.gt), raw)
        XCTAssertTrue(row.calls.allSatisfy { $0.phaseSet == nil })
        XCTAssertEqual(row.calls.map(\.isComplete), raw.map { !$0.contains(".") })
        XCTAssertEqual(row.calls.map(\.hasAlternate),
                       [false, true, false, true, true, true, false, false, false, true, true, false])
    }

    func testLocalLikelihoodsDoNotRenumberGlobalAllelesOrCreatePhase() throws {
        let row = try site("GT:LAD:LPL:LAA:QL:PS", ["0|2:10,8:40,0,80:2:47:903", "0/0:11:0::12:.", ".", "2/2"])
        XCTAssertEqual(row.calls.map(\.gt), ["0|2", "0/0", ".", "2/2"])
        XCTAssertEqual(row.calls.map(\.phaseSet), ["903", nil, nil, nil])
        let absent = try site("DP:GQ", ["12:70", "."])
        XCTAssertTrue(absent.calls.allSatisfy { $0.gt == "." && !$0.isComplete && !$0.hasAlternate })
        XCTAssertEqual(try site("DP:GT", ["22:1/2"]).calls.first?.gt, "1/2")
    }

    func testSymbolicAndBreakendAllelesDoNotExpandIntoSequence() throws {
        let alt = "<DEL>,*,<NON_REF>,C[chr3:123[,<INS:ME:ALU>"
        let row = try site("GT:PS", ["4/5:.", "2", "0|1:33"], alt: alt)
        XCTAssertEqual(row.alt, alt)
        XCTAssertEqual(row.calls.map(\.phaseSet), [nil, nil, "33"])
        XCTAssertTrue(row.calls.allSatisfy(\.hasAlternate))
        XCTAssertFalse(try site("GT", ["0/0"], alt: ".").calls[0].hasAlternate)
        XCTAssertThrowsError(try site("GT", ["0/1"], alt: "."))
    }

    func testRejectsMalformedCallsAndColumns() throws {
        for gt in ["0//1", "||1", "0|", "-1", "+1", "1.0", "0\\1", "1/3", "A", "0 1", "1/9999999999999999999999"] {
            XCTAssertThrowsError(try site("GT", [gt]), gt)
        }
        for alt in [",A", "A,", "A,,T", "A,."] {
            XCTAssertThrowsError(try site("GT", ["0"], alt: alt))
        }
        XCTAssertThrowsError(try site("GT:GT", ["0:0"]))
        XCTAssertThrowsError(try site("GT", ["0:0"]))
        XCTAssertThrowsError(try site("GT:DP", [":20"]))
        let row = "chr1\t1\t.\tA\tG\t.\t.\t.\tGT\t0/1"
        for count in [0, 2, Int.max] {
            XCTAssertThrowsError(try PanCohort.Site(line: row, ordinal: 1, sampleCount: count))
        }
        for malformed in [row + "\t0/0", row.replacingOccurrences(of: "\t1\t", with: "\t0\t"),
                          row.replacingOccurrences(of: "\tA\t", with: "\t.\t"),
                          row + String(repeating: "0", count: 16 * 1024 * 1024)] {
            XCTAssertThrowsError(try PanCohort.Site(line: malformed, ordinal: 1, sampleCount: 1)) {
                XCTAssertTrue($0 is PanError)
            }
        }
    }
}
