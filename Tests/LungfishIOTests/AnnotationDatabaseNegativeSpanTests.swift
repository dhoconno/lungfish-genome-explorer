// AnnotationDatabaseNegativeSpanTests.swift - A BED line with a negative span, at import and at read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-RECORD-NEGATIVE-SPAN-TRAP (review X2-4 ruling 5 and backlog 1). `createFromBED` stored a line whose start is
// below 0, whose end is before its start, or whose block runs below 0 or past its end, and every reader then stopped the
// process at `AnnotationInterval.init` through `AnnotationDatabaseRecord.toAnnotation()`.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO
import LungfishTestSupport
import SQLite3

final class AnnotationDatabaseNegativeSpanTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = try TestTempDirectory.make(prefix: "negative-span")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
        try super.tearDownWithError()
    }

    /// Two good lines: a two-block mRNA and a one-block gene.
    static let goodLines = [
        "chr1\t10\t60\tgeneA\t0\t+\t10\t60\t0\t2\t20,20,\t0,30,\tmRNA",
        "chr1\t200\t260\tgeneC\t0\t-\t200\t260\t0\t1\t60,\t0,\tgene",
    ]

    /// Each bad line, which goes between the two good lines, and the words its refusal gives after the feature's place.
    static let badLines: [(line: String, name: String, fault: String)] = [
        ("chr2\t500\t400\tswapped\t0\t+", "swapped", "ends before it starts"),
        ("chr2\t-20\t50\tbelowZero\t0\t+", "belowZero", "starts below 0"),
        ("chr2\t100\t300\tnegativeBlock\t0\t+\t100\t300\t0\t2\t50,-10,\t0,150,\tmRNA", "negativeBlock",
         "has block 2 with a size below 0"),
        ("chr2\t10\t300\tblockBeforeZero\t0\t+\t10\t300\t0\t2\t50,100,\t-30,150,\tmRNA", "blockBeforeZero",
         "has block 1 starting below 0"),
        ("chr2\t100\t300\tblockPastEnd\t0\t+\t100\t300\t0\t2\t50,100,\t0,150,\tmRNA", "blockPastEnd",
         "has block 2 running past its end"),
    ]

    /// Item 1. A three-line file whose middle line holds a negative span is refused by the line number, the feature's
    /// name and its chromosome, and no database is written. The base stored all three rows.
    func testABEDLineWithANegativeSpanIsRefusedByNameAndNothingIsStored() throws {
        for bad in Self.badLines {
            let bed = root.appendingPathComponent("\(bad.name).bed")
            let database = root.appendingPathComponent("\(bad.name).db")
            try ([Self.goodLines[0], bad.line, Self.goodLines[1]].joined(separator: "\n") + "\n")
                .write(to: bed, atomically: true, encoding: .utf8)

            XCTAssertThrowsError(try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database), bad.name) { error in
                XCTAssertEqual(
                    error.localizedDescription,
                    "Failed to create annotation database: Feature \"\(bad.name)\" on chr2 (line 2 of \(bad.name).bed) "
                        + "\(bad.fault), so nothing was stored. Fix the line and try again."
                )
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: database.path), "\(bad.name): no database is written")
        }
    }

    /// Item 1's control. The two good lines alone store two rows, and a blank or comment line before the bad line counts.
    func testGoodLinesStoreAndTheLineNumberCountsBlankAndCommentLines() throws {
        let bed = root.appendingPathComponent("good.bed")
        try (Self.goodLines.joined(separator: "\n") + "\n").write(to: bed, atomically: true, encoding: .utf8)
        XCTAssertEqual(try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: root.appendingPathComponent("good.db")), 2)

        let numbered = root.appendingPathComponent("numbered.bed")
        try ("# header\n\n" + Self.goodLines[0] + "\n" + Self.badLines[0].line + "\n")
            .write(to: numbered, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(
            try AnnotationDatabase.createFromBED(bedURL: numbered, outputURL: root.appendingPathComponent("numbered.db"))
        ) { error in
            XCTAssertTrue(error.localizedDescription.contains("(line 4 of numbered.bed)"), error.localizedDescription)
        }
    }

    // MARK: - Item 2, a row an earlier import stored

    static let childDatabaseKey = "LUNGFISH_NEGATIVE_SPAN_CHILD_DATABASE"

    /// Runs only as the child of `testAStoredNegativeSpanReadsWithoutStoppingTheProcess`, which names the database. It
    /// converts every row and writes one line a row, `name<TAB>start-end,...`, sorted, to `<database>.read`.
    func testChildConvertsEveryStoredRow() throws {
        guard let path = ProcessInfo.processInfo.environment[Self.childDatabaseKey] else {
            throw XCTSkip("runs only as the child of testAStoredNegativeSpanReadsWithoutStoppingTheProcess")
        }
        let lines = try AnnotationDatabase(url: URL(fileURLWithPath: path)).query(limit: 100).map { record in
            record.name + "\t" + record.toAnnotation().intervals.map { "\($0.start)-\($0.end)" }.joined(separator: ",")
        }
        try (lines.sorted().joined(separator: "\n") + "\n").write(toFile: path + ".read", atomically: true, encoding: .utf8)
    }

    /// Item 2 and item 3. A track attached before the import refused these lines holds them, and reading it must not stop
    /// the process: the good rows read as stored, and each bad row reads clamped (a bad block reads cut at 0, and a block
    /// left empty is dropped). The conversion runs in a child test process, so the base stops the child and not this test.
    func testAStoredNegativeSpanReadsWithoutStoppingTheProcess() async throws {
        let bed = root.appendingPathComponent("good.bed")
        try (Self.goodLines.joined(separator: "\n") + "\n").write(to: bed, atomically: true, encoding: .utf8)
        let database = root.appendingPathComponent("attached-before.db")
        XCTAssertEqual(try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database), 2)

        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &connection), SQLITE_OK)
        let insert = """
            INSERT INTO annotations (name, type, chromosome, start, end, strand, block_count, block_sizes, block_starts) VALUES
            ('swapped', 'gene', 'chr2', 500, 400, '+', NULL, NULL, NULL),
            ('belowZero', 'gene', 'chr2', -20, 50, '+', NULL, NULL, NULL),
            ('negativeBlock', 'mRNA', 'chr2', 100, 300, '+', 2, '50,-10,', '0,150,'),
            ('blockBeforeZero', 'mRNA', 'chr2', 10, 300, '+', 2, '50,100,', '-30,150,')
            """
        XCTAssertEqual(sqlite3_exec(connection, insert, nil, nil, nil), SQLITE_OK)
        sqlite3_close(connection)

        var environment = ProcessInfo.processInfo.environment
        environment[Self.childDatabaseKey] = database.path
        let spec = ToolProcessSpec(
            executableURL: try XCTUnwrap(Bundle.main.executableURL),
            arguments: [
                "-XCTest", "LungfishIOTests.AnnotationDatabaseNegativeSpanTests/testChildConvertsEveryStoredRow",
                Bundle(for: Self.self).bundleURL.path,
            ],
            environment: environment, timeout: WaitBudget.lookup.duration, label: "negative span child read"
        )
        let result = try await ToolProcess.run(spec)
        XCTAssertTrue(result.isSuccess, "reading the stored rows stopped the process: \(result.stderrWholeLines)")
        guard result.isSuccess else { return }
        XCTAssertEqual(
            try String(contentsOfFile: database.path + ".read", encoding: .utf8),
            "belowZero\t0-50\nblockBeforeZero\t0-30,160-260\ngeneA\t10-30,40-60\ngeneC\t200-260\nnegativeBlock\t100-150\nswapped\t500-500\n"
        )
    }
}
