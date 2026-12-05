// AnnotationDatabaseBEDFaultCountTests.swift - A BED file with several bad lines is refused once, with a count
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-BED-REFUSAL-FIRST-LINE-ONLY (backlog-zero lane W3A-10). `createFromBED` threw at the first bad line, so a BED
// of many minus-strand BLAST hits written end before start took one attach per bad line to find them all.

import Foundation
import XCTest
@testable import LungfishIO
import LungfishTestSupport

final class AnnotationDatabaseBEDFaultCountTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = try TestTempDirectory.make(prefix: "bed-fault-count")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
        try super.tearDownWithError()
    }

    /// Three swapped lines around a good one: the refusal names line 1 and counts the 2 more, and no database is written,
    /// since the import's transaction rolls back. The base named line 1 alone.
    func testThreeSwappedLinesAreRefusedOnceNamingLineOneAndTwoMore() throws {
        let bed = root.appendingPathComponent("hits.bed")
        let database = root.appendingPathComponent("hits.db")
        try [
            "chr1\t500\t400\thit1\t0\t-",
            "chr1\t10\t60\tgeneA\t0\t+",
            "chr1\t700\t650\thit2\t0\t-",
            "chr1\t900\t800\thit3\t0\t-",
        ].joined(separator: "\n").appending("\n").write(to: bed, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "Failed to create annotation database: Feature \"hit1\" on chr1 (line 1 of hits.bed) ends before it starts, "
                    + "and 2 more lines have a bad start, end or block, so nothing was stored. Fix the 3 lines and try again."
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: database.path), "no database is written")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["hits.bed"], "no staging file is left")
    }

    /// One more bad line of another fault is counted in the singular, and the first line keeps its own fault's words.
    func testOneMoreBadLineOfAnotherFaultIsCountedInTheSingular() throws {
        let bed = root.appendingPathComponent("mixed.bed")
        try [
            "chr1\t10\t60\tgeneA\t0\t+",
            "chr1\t-20\t50\tbelowZero\t0\t+",
            "chr1\t100\t300\tnegativeBlock\t0\t+\t100\t300\t0\t2\t50,-10,\t0,150,\tmRNA",
        ].joined(separator: "\n").appending("\n").write(to: bed, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(
            try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: root.appendingPathComponent("mixed.db"))
        ) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "Failed to create annotation database: Feature \"belowZero\" on chr1 (line 2 of mixed.bed) starts below 0, "
                    + "and 1 more line has a bad start, end or block, so nothing was stored. Fix the 2 lines and try again."
            )
        }
    }
}
