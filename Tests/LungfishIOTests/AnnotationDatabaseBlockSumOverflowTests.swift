// AnnotationDatabaseBlockSumOverflowTests.swift - A BED12 line whose block sum passes Int.max does not attach
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-BLOCK-SUM-OVERFLOW-TRAP (probe lane PA2, reviews X2-4B backlog 6 and X2-4). `toAnnotation()` adds
// `start + startArr[i] + sizeArr[i]`, and `bundle extract-annotations` adds `record.start + starts[index]`; both stop the
// process on an overflow near Int.max. The probe asks whether a BED12 line that would overflow still attaches after
// X2-4B's refusal, which checks each block without adding (`AnnotationDatabase+Building.swift`, "no overflow").

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO
import LungfishTestSupport

final class AnnotationDatabaseBlockSumOverflowTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = try TestTempDirectory.make(prefix: "block-sum-overflow")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
        try super.tearDownWithError()
    }

    private static let start = Int.max - 10
    private static let end = Int.max

    /// Each line whose block start plus block size, added to the feature's start, would pass Int.max, and one whose block
    /// start is Int.min, is refused by name before anything is stored, so no reader adds them.
    func testABED12LineWhoseBlockSumWouldPassIntMaxIsRefusedAndNothingIsStored() throws {
        let (start, end) = (Self.start, Self.end)
        let cases: [(name: String, line: String, fault: String)] = [
            ("farBlock", "chr1\t\(start)\t\(end)\tfarBlock\t0\t+\t\(start)\t\(end)\t0\t2\t5,5,\t0,\(Int.max),\tmRNA",
             "has block 2 running past its end"),
            ("hugeBlock", "chr1\t\(start)\t\(end)\thugeBlock\t0\t+\t\(start)\t\(end)\t0\t2\t5,\(Int.max),\t0,5,\tmRNA",
             "has block 2 running past its end"),
            ("lowBlock", "chr1\t10\t300\tlowBlock\t0\t+\t10\t300\t0\t2\t5,5,\t0,\(Int.min),\tmRNA",
             "has block 2 starting below 0"),
        ]
        for item in cases {
            let bed = root.appendingPathComponent("\(item.name).bed")
            let database = root.appendingPathComponent("\(item.name).db")
            try (item.line + "\n").write(to: bed, atomically: true, encoding: .utf8)

            XCTAssertThrowsError(try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database), item.name) { error in
                XCTAssertEqual(
                    error.localizedDescription,
                    "Failed to create annotation database: Feature \"\(item.name)\" on chr1 (line 1 of \(item.name).bed) "
                        + "\(item.fault), so nothing was stored. Fix the line and try again."
                )
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: database.path), "\(item.name) writes no database")
        }
    }

    /// A valid two-block line that ends at Int.max attaches and reads its blocks back without a trap.
    func testAValidTwoBlockLineThatEndsAtIntMaxReadsItsBlocks() throws {
        let (start, end) = (Self.start, Self.end)
        let bed = root.appendingPathComponent("atMax.bed")
        let database = root.appendingPathComponent("atMax.db")
        try "chr1\t\(start)\t\(end)\tatMax\t0\t+\t\(start)\t\(end)\t0\t2\t2,3,\t0,7,\tmRNA\n"
            .write(to: bed, atomically: true, encoding: .utf8)

        XCTAssertEqual(try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database), 1)
        let record = try XCTUnwrap(
            AnnotationDatabase(url: database).lookupAnnotation(name: "atMax", chromosome: "chr1", start: start, end: end)
        )
        XCTAssertEqual(
            record.toAnnotation().intervals.map { [$0.start, $0.end] }, [[start, start + 2], [start + 7, end]]
        )
    }
}
