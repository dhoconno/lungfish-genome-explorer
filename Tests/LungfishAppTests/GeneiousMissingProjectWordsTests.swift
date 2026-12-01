// GeneiousMissingProjectWordsTests.swift - a project folder that is not there is missing, not unsafe
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
@testable import LungfishApp

/// GENEIOUS-MISSING-PROJECT-WORDS. `--project` naming a folder that does not exist printed
/// `Owned work-directory path is unsafe: <path>`, or for a name without `.lungfish` the words of a missing project
/// context, and neither says to create the project first.
final class GeneiousMissingProjectWordsTests: XCTestCase {
    func testAMissingProjectFolderIsSaidToBeMissingWithTheStepToCreateIt() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try ">ref\nACGT\n".write(to: source.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)

        for name in ["Missing.lungfish", "none"] {
            let missing = root.appendingPathComponent(name, isDirectory: true)
            do {
                let result = try await stageTestService().importGeneiousExport(sourceURL: source, projectURL: missing)
                XCTFail("\(name): a missing project must stop the import, not report \(result.collectionURL.lastPathComponent).")
            } catch {
                let words = error.localizedDescription
                XCTAssertTrue(words.contains("does not exist"), "\(name): \(words)")
                XCTAssertTrue(words.contains("Create the project first"), "\(name): \(words)")
                XCTAssertFalse(words.contains("unsafe"), "\(name): the path is missing, not unsafe: \(words)")
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path), "\(name): the import must not make the project.")
        }
    }

    /// The control. The words stay for the commands that meet a path that is there and cannot be trusted.
    func testAnUnsafePathStillReadsUnsafe() {
        XCTAssertEqual(
            OwnedWorkDirectoryMarkerError.unsafePath("/x").errorDescription,
            "Owned work-directory path is unsafe: /x"
        )
    }
}
