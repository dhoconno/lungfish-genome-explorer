// AnnotationDatabaseBEDCRLFTests.swift - A BED file with CRLF line ends stores every line
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-BED-CRLF-ONE-LINE (probe lane PA2, review X2-4B backlog 1). Swift reads "\r\n" as one Character, and
// `split(separator: "\n")` does not match it, so `createFromBED` could read a CRLF file as one line: only its first
// feature stored, silently, and every refusal saying "line 1". Every attach of a BED file, from the app or the CLI, runs
// `ReferenceBundleAnnotationImportService`, which hands the person's file to `createFromBED` unchanged.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO
import LungfishTestSupport

final class AnnotationDatabaseBEDCRLFTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = try TestTempDirectory.make(prefix: "bed-crlf")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
        try super.tearDownWithError()
    }

    /// A two-line BED6 file written on Windows stores two rows, each with its own name and strand.
    func testATwoLineCRLFBED6FileStoresBothFeatures() throws {
        let bed = root.appendingPathComponent("two-crlf.bed")
        try Data("chr1\t10\t60\tgeneA\t0\t+\r\nchr1\t200\t260\tgeneB\t0\t-\r\n".utf8).write(to: bed)
        let database = root.appendingPathComponent("two-crlf.db")

        let stored = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)

        XCTAssertEqual(stored, 2, "both lines of the CRLF file are features")
        let rows = try AnnotationDatabase(url: database).queryByRegion(chromosome: "chr1", start: 0, end: 1_000)
            .sorted { $0.start < $1.start }
        XCTAssertEqual(rows.map(\.name), ["geneA", "geneB"])
        XCTAssertEqual(rows.map(\.strand), ["+", "-"], "no strand holds the line end or the next line")
        XCTAssertEqual(rows.map(\.end), [60, 260])
    }

    /// A two-line BED6 file with lone "\r" line ends (Excel for Mac's text save) stores two rows.
    func testATwoLineCRBED6FileStoresBothFeatures() throws {
        let bed = root.appendingPathComponent("two-cr.bed")
        try Data("chr1\t10\t60\tgeneA\t0\t+\rchr1\t200\t260\tgeneB\t0\t-\r".utf8).write(to: bed)
        let database = root.appendingPathComponent("two-cr.db")

        let stored = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)

        XCTAssertEqual(stored, 2, "both lines of the CR file are features")
        let rows = try AnnotationDatabase(url: database).queryByRegion(chromosome: "chr1", start: 0, end: 1_000)
            .sorted { $0.start < $1.start }
        XCTAssertEqual(rows.map(\.strand), ["+", "-"], "no strand holds the line end or the next line")
    }

    /// A refusal in a CRLF file names the line it is on, not line 1.
    func testARefusalInACRLFFileNamesItsOwnLine() throws {
        let bed = root.appendingPathComponent("swapped-crlf.bed")
        try Data("chr1\t10\t60\tgeneA\t0\t+\r\nchr1\t500\t400\tswapped\t0\t+\r\n".utf8).write(to: bed)
        let database = root.appendingPathComponent("swapped-crlf.db")

        XCTAssertThrowsError(try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "Failed to create annotation database: Feature \"swapped\" on chr1 (line 2 of swapped-crlf.bed) "
                    + "ends before it starts, so nothing was stored. Fix the line and try again."
            )
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: database.path), "the refusal writes no database")
    }
}
