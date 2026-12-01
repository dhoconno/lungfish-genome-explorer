// RNASeqCellMapWriterNameTests.swift - The cell-map writer applies the result-folder name rule (backlog zero lane X5-7)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-CELLMAP-OUTPUT-NAME-UNCHECKED. `RNASeqResultWriter.write` refuses a result name whose stem the sample sanitizer would
// change, before it makes a stage, because a name such as `a:b` fails on an ExFAT drive with a system message. `writeCellMap`
// is the same writer's second door, and the import and compute commands check the name before they reach it, but a caller that
// skips that check reached the disk. The writer now holds the rule itself.

import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

final class RNASeqCellMapWriterNameTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-cell-map-name") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    func testACellMapNameTheSampleRuleWouldChangeIsRefusedBeforeAnyFileIsWritten() throws {
        let parent = try CellMapFixture.parent(in: root)
        let analyses = root.appendingPathComponent("Analyses", isDirectory: true)
        try FileManager.default.createDirectory(at: analyses, withIntermediateDirectories: true)
        let request = CellMapFixture.request(parent: parent)
        let cases: [(name: String, suggested: String)] = [("a:b", "a_b"), ("what?", "what"), ("my run", "my_run")]
        for (name, suggested) in cases {
            let result = analyses.appendingPathComponent("\(name).lungfishrnaseq", isDirectory: true)
            XCTAssertThrowsError(try CellMapFixture.write(request, to: result), "\(name) is refused") { error in
                XCTAssertEqual(
                    error as? RNASeqResultWriterError,
                    .folderNameWouldChange(name: "\(name).lungfishrnaseq", suggested: "\(suggested).lungfishrnaseq"))
            }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: analyses.path), [],
                           "\(name) wrote nothing, not a stage and not a result")
            // A base that wrote the folder must not hide the next case.
            try? FileManager.default.removeItem(at: result)
        }
    }

    /// The rule leaves a clean name alone, so the cell maps that import and compute write are as before.
    func testACleanCellMapNameIsWrittenAsBefore() throws {
        let parent = try CellMapFixture.parent(in: root)
        let result = root.appendingPathComponent("pbmc-tsne.lungfishrnaseq", isDirectory: true)
        XCTAssertNoThrow(try CellMapFixture.write(CellMapFixture.request(parent: parent), to: result))
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.path))
    }
}
