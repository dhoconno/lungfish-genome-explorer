// ProjectTempDirectoryMissingProjectTests.swift - a project folder that is not there is missing, not unsafe
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishIO

/// MISSING-PROJECT-SAYS-UNSAFE-OTHER-COMMANDS. Every CLI command but `import geneious`, given a `--project` that does
/// not exist, said "Owned work-directory path is unsafe: <path>", which names no step. The work folder is made by
/// `ProjectTempDirectory.create`, so a missing project must be said to be missing there.
final class ProjectTempDirectoryMissingProjectTests: XCTestCase {
    private func scratch() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ptd-missing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testAMissingProjectFolderIsSaidToBeMissingNotUnsafe() throws {
        let missing = try scratch().appendingPathComponent("none.lungfish", isDirectory: true)

        XCTAssertThrowsError(try ProjectTempDirectory.create(prefix: "x", in: missing)) { error in
            let words = error.localizedDescription
            XCTAssertTrue(words.contains("does not exist"), words)
            XCTAssertFalse(words.contains("unsafe"), "The path is missing, not unsafe: \(words)")
            XCTAssertTrue(words.contains("Check the project path"), "The words must say what to check: \(words)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path), "A missing project must not be made.")
    }

    /// The control. A project path that is a link to nothing is there, as a link, and stays unsafe.
    func testAProjectPathThatIsADanglingLinkStaysUnsafe() throws {
        let root = try scratch()
        let link = root.appendingPathComponent("link.lungfish", isDirectory: true)
        try FileManager.default.createSymbolicLink(
            atPath: link.path,
            withDestinationPath: root.appendingPathComponent("gone.lungfish").path
        )

        XCTAssertThrowsError(try ProjectTempDirectory.create(prefix: "x", in: link)) { error in
            XCTAssertEqual(error as? OwnedWorkDirectoryMarkerError, .unsafePath(link.path))
        }
    }
}
