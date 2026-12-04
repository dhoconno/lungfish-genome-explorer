// RNASeqQuantMissingSalmonWordsTests.swift - The words of `rnaseq quant` on a Mac with no salmon
// (backlog-zero wave 2 lane X5-6, RNASEQ-QUANT-MISSING-SALMON-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// `rnaseq index` names the RNA-Seq Analysis pack when salmon is missing. `rnaseq quant` printed the tool runner's own line,
/// "Required tool 'salmon' was not found in the expected location.", which says nothing about what to install.
final class RNASeqQuantMissingSalmonWordsTests: XCTestCase {
    private var root: URL!
    private var savedRoot: String?

    override func setUp() async throws {
        savedRoot = ProcessInfo.processInfo.environment["LUNGFISH_STORAGE_ROOT"]
        root = try TestTempDirectory.make(prefix: "rnaseq-quant-no-salmon").resolvingSymlinksInPath()
        await NativeToolRunner.shared.clearCache()
    }

    /// `--storage-root` sets `LUNGFISH_STORAGE_ROOT` in the process, which is also where salmon is looked for.
    override func tearDown() async throws {
        if let savedRoot { setenv("LUNGFISH_STORAGE_ROOT", savedRoot, 1) } else { unsetenv("LUNGFISH_STORAGE_ROOT") }
        await NativeToolRunner.shared.clearCache()
        TestTempDirectory.cleanup(root)
    }

    /// Runs `rnaseq quant` on `storage` for one bundle and returns what it wrote to standard error and what it ended with. The
    /// set is read before any bundle or the project, so neither is made.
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

    func testAMacWithNoSalmonEndsInTheWordsOfRnaseqIndexThatNameTheRNASeqPack() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id

        let (words, thrown) = try await runQuant(set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.dependency.exitCode, "ended with \(String(describing: thrown))")
        XCTAssertEqual(words, "Error: salmon is not installed. Install the RNA-Seq Analysis pack on the Packs tab of Plugin Manager.\n")
    }

    /// RNASEQ-SALMON-VERSION-UNKNOWN-EXIT. A salmon environment with no conda-meta is a broken install of the pack, so quant
    /// exits 126 as a missing tool does, and names the pack by its name in Plugin Manager. It exited 3 and named "the RNA-seq
    /// pack". The version is read before any bundle or the project, so neither is made.
    func testASalmonWhoseVersionCannotBeReadExitsAsAMissingToolAndNamesThePack() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id
        try SIGTERMPinSupport.writeExecutable("#!/bin/sh\nexit 0\n", at: storage.appendingPathComponent("conda/envs/salmon/bin/salmon"))

        let (words, thrown) = try await runQuant(set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.dependency.exitCode, "ended with \(String(describing: thrown))\n\(words)")
        XCTAssertTrue(words.hasPrefix("Error: Lungfish could not read the version of salmon from its environment at "), words)
        XCTAssertTrue(words.hasSuffix("Install the RNA-Seq Analysis pack again, on the Packs tab of Plugin Manager.\n"), words)
    }
}
