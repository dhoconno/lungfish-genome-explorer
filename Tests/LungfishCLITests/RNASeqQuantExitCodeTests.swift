// RNASeqQuantExitCodeTests.swift - What `rnaseq quant` exits with on a damaged set and on a Mac with no salmon
// (backlog-zero 2026-11-29 lane W3-2, RNASEQ-EXIT-CODES-DAMAGED-SET)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// One exit rule (ruling ARCH binds 4): a refused input exits 3 and a missing tool 126. A damaged set fell to exit 1 in
/// `quant` where `index` exits 3, and a missing salmon exited 1.
final class RNASeqQuantExitCodeTests: XCTestCase {
    private var root: URL!
    private var savedRoot: String?

    override func setUp() async throws {
        savedRoot = ProcessInfo.processInfo.environment["LUNGFISH_STORAGE_ROOT"]
        root = try TestTempDirectory.make(prefix: "rnaseq-quant-exit").resolvingSymlinksInPath()
        await NativeToolRunner.shared.clearCache()
    }

    /// `--storage-root` sets `LUNGFISH_STORAGE_ROOT` in the process, which is also where salmon is looked for.
    override func tearDown() async throws {
        if let savedRoot { setenv("LUNGFISH_STORAGE_ROOT", savedRoot, 1) } else { unsetenv("LUNGFISH_STORAGE_ROOT") }
        await NativeToolRunner.shared.clearCache()
        TestTempDirectory.cleanup(root)
    }

    /// Runs `rnaseq quant <bundle> --project <project> --set <id>` on `storage` and returns what it wrote to standard error
    /// and what it ended with. The set is read before any bundle or the project, so neither is made.
    private func runQuant(set id: String, storage: URL) async throws -> (words: String, thrown: (any Error)?) {
        let bundle = root.appendingPathComponent("sample.lungfishfastq", isDirectory: true)
        let project = root.appendingPathComponent("project.lungfish", isDirectory: true)
        let command = try RNASeqCommand.QuantSubcommand.parse(
            [bundle.path, "--project", project.path, "--set", id, "--storage-root", storage.path])
        let pipe = Pipe()
        let original = dup(STDERR_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        var thrown: (any Error)?
        do { try await command.execute(argv: ["lungfish-cli", "rnaseq", "quant"]) } catch { thrown = error }
        fflush(stderr)
        dup2(original, STDERR_FILENO)
        close(original)
        pipe.fileHandleForWriting.closeFile()
        return (String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "", thrown)
    }

    /// `settled` reads each derived file's size against the manifest, so a cut file is the damage it sees today.
    func testASetWithACutFileExitsAsARefusedInput() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let manifest = try ReferenceSetManifest.load(from: set)
        let file = try XCTUnwrap(manifest.derived.files.first { $0.size > 1 })
        let url = set.appendingPathComponent(file.path)
        let bytes = try Data(contentsOf: url)
        try bytes.prefix(bytes.count / 2).write(to: url)

        let (words, thrown) = try await runQuant(set: manifest.id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.inputError.exitCode, "ended with \(String(describing: thrown))")
        XCTAssertTrue(words.hasPrefix("Error: The reference set \(manifest.id) differs from its manifest"), words)
    }

    func testAMacWithNoSalmonExitsAsAMissingTool() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id

        let (words, thrown) = try await runQuant(set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.dependency.exitCode, "ended with \(String(describing: thrown))")
        XCTAssertTrue(words.hasPrefix("Error: "), words)
    }
}
