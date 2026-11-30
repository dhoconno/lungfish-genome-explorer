// GenBankClipBlocksPastEndTests.swift - The GenBank download clip cuts a feature's blocks with its end
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// X2-4B finding 1. `BundleBuildHelpers.clipBEDCoordinates` (the GenBank download path) cut a line's end to its sequence's
// length and left its blocks, so a block ran past the end. `AnnotationDatabase.createFromBED` now refuses such a line
// (ANNOTATION-RECORD-NEGATIVE-SPAN-TRAP), which would fail the whole download for one feature past its sequence's end.

import Foundation
import XCTest
import LungfishIO
@testable import LungfishWorkflow
import LungfishTestSupport

final class GenBankClipBlocksPastEndTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = try TestTempDirectory.make(prefix: "genbank-clip-blocks")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
        try super.tearDownWithError()
    }

    /// On a 100-base sequence: `pastEnd` has blocks [10,40) and [90,130), `lastGone` has [10,40), [60,65) and [110,130),
    /// and `inside` ends before the end. The clip cuts each end to 100 and the blocks with it, a block wholly past the end
    /// goes, and the import stores all three rows.
    func testTheClipCutsBlocksWithTheEndSoTheDownloadStoresEveryFeature() throws {
        let bed = root.appendingPathComponent("download.bed")
        try ("seq\t10\t130\tpastEnd\t0\t+\t10\t130\t0,0,0\t2\t30,40,\t0,80,\tCDS\n"
            + "seq\t10\t130\tlastGone\t0\t+\t10\t130\t0,0,0\t3\t30,5,20,\t0,50,100,\tmRNA\n"
            + "seq\t0\t20\tinside\t0\t+\t0\t20\t0,0,0\t1\t20,\t0,\tgene\n")
            .write(to: bed, atomically: true, encoding: .utf8)
        try BundleBuildHelpers.clipBEDCoordinates(bedURL: bed, chromosomeSizes: [("seq", 100)])

        let databaseURL = root.appendingPathComponent("download.db")
        XCTAssertEqual(try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: databaseURL), 3)
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { return }
        let rows = try AnnotationDatabase(url: databaseURL).query(limit: 10)
        let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.name, $0) })
        let pastEnd = try XCTUnwrap(byName["pastEnd"])
        XCTAssertEqual([pastEnd.end, pastEnd.blockCount], [100, 2])
        XCTAssertEqual([pastEnd.blockSizes, pastEnd.blockStarts], ["30,10,", "0,80,"])
        let lastGone = try XCTUnwrap(byName["lastGone"])
        XCTAssertEqual([lastGone.end, lastGone.blockCount], [100, 2])
        XCTAssertEqual([lastGone.blockSizes, lastGone.blockStarts], ["30,5,", "0,50,"])
        let inside = try XCTUnwrap(byName["inside"])
        XCTAssertEqual([inside.end, inside.blockCount], [20, 1])
        XCTAssertEqual([inside.blockSizes, inside.blockStarts], ["20,", "0,"], "a line the clip leaves whole keeps its blocks")
    }
}
