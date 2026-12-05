// GeneiousMissingProjectExitTests.swift - import geneious refuses a project folder that does not exist with exit 3
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI

/// Lane W3C-5, row GENEIOUS-MISSING-PROJECT-EXIT. `import geneious` exited 3 for a missing source and 64 for a missing
/// project, since only the source was checked before the service ran. A refusal exits 3 before any folder exists
/// (`docs/contracts/ADDING-AN-OPERATION.md`), so the project is checked beside the source. The words are those the service
/// gave.
final class GeneiousMissingProjectExitTests: XCTestCase {
    func testAnAbsentProjectIsRefusedWithExit3AndNoFolderIsMade() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let source = try ImportStreamCapture.geneiousSource(scratch)
        let absent = scratch.root.appendingPathComponent("Absent.lungfish", isDirectory: true)
        let command = try ImportCommand.GeneiousSubcommand.parse([source.path, "--project", absent.path])

        let output = try await ImportStreamCapture.capture(in: scratch) { try await command.run() }

        XCTAssertEqual(output.thrown as? ExitCode, CLIExitCode.inputError.exitCode, "\(String(describing: output.thrown))")
        XCTAssertEqual(
            output.standardError,
            ["Error: The project folder /work/Absent.lungfish does not exist. "
                + "Create the project first, or give the path of an existing project."]
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: absent.path), "the refusal makes no folder")
    }
}
