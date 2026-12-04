// RNASeqIndexErrorsTests.swift - What `rnaseq index` prints and exits with when the set or salmon is the trouble
// (sweep 2026-11-28 lane M5, RNASEQ-INDEX-ERRORS-NO-NEXT-STEP)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

/// A damaged set and a missing salmon reached ArgumentParser, which printed its own line and exited 1. The leaf prints its
/// `Error:` line and exits as an input error, as it does for every other refusal of an index.
final class RNASeqIndexErrorsTests: XCTestCase {
    private var root: URL!
    private var savedRoot: String?

    override func setUp() async throws {
        savedRoot = ProcessInfo.processInfo.environment["LUNGFISH_STORAGE_ROOT"]
        root = try TestTempDirectory.make(prefix: "rnaseq-index-errors").resolvingSymlinksInPath()
        await NativeToolRunner.shared.clearCache()
    }

    /// `--storage-root` sets `LUNGFISH_STORAGE_ROOT` in the process, which is also where salmon is looked for.
    override func tearDown() async throws {
        if let savedRoot { setenv("LUNGFISH_STORAGE_ROOT", savedRoot, 1) } else { unsetenv("LUNGFISH_STORAGE_ROOT") }
        await NativeToolRunner.shared.clearCache()
        TestTempDirectory.cleanup(root)
    }

    /// Runs `rnaseq index --set <id>` on `storage` and returns what it wrote to standard error and what it ended with.
    private func runIndex(set id: String, storage: URL) async throws -> (words: String, thrown: (any Error)?) {
        let command = try RNASeqCommand.IndexSubcommand.parse(["--set", id, "--storage-root", storage.path])
        let pipe = Pipe()
        let original = dup(STDERR_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        var thrown: (any Error)?
        do { try await command.run() } catch { thrown = error }
        fflush(stderr)
        dup2(original, STDERR_FILENO)
        close(original)
        pipe.fileHandleForWriting.closeFile()
        return (String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "", thrown)
    }

    func testASetWhoseManifestNamesAnotherIDEndsInTheErrorLineAndAnInputError() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        var manifest = try ReferenceSetManifest.load(from: set)
        let id = manifest.id
        manifest.id = "another-set-0123456789ab"
        try manifest.encoded().write(to: set.appendingPathComponent(ReferenceSetManifest.filename))

        let (words, thrown) = try await runIndex(set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.inputError.exitCode, "ended with \(String(describing: thrown))")
        XCTAssertTrue(
            words.hasPrefix("Error: The reference set \(id) differs from its manifest at \(ReferenceSetManifest.filename)."), words)
        XCTAssertEqual(words.split(separator: "\n").count, 1, "one line, so a script can read it: \(words)")
    }

    /// A missing tool exits 126, as every other missing-tool route does (ruling ARCH binds 4, RNASEQ-EXIT-CODES-DAMAGED-SET).
    func testAMacWithNoSalmonEndsInWordsThatNameTheRNASeqPackAndAMissingToolExit() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id

        let (words, thrown) = try await runIndex(set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.dependency.exitCode, "ended with \(String(describing: thrown))")
        XCTAssertEqual(words, "Error: salmon is not installed. Install the RNA-Seq Analysis pack on the Packs tab of Plugin Manager.\n")
    }

    /// RNASEQ-SALMON-VERSION-UNKNOWN-EXIT. A salmon environment with no conda-meta is a broken install of the pack, so the
    /// command exits 126 as a missing tool does, and names the pack by its name in Plugin Manager. It exited 3 and named
    /// "the RNA-seq pack". The version is read before this Mac is, so no room is needed.
    func testASalmonWhoseVersionCannotBeReadExitsAsAMissingToolAndNamesThePack() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id
        try SIGTERMPinSupport.writeExecutable("#!/bin/sh\nexit 0\n", at: storage.appendingPathComponent("conda/envs/salmon/bin/salmon"))

        let (words, thrown) = try await runIndex(set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.dependency.exitCode, "ended with \(String(describing: thrown))\n\(words)")
        XCTAssertTrue(words.hasPrefix("Error: Lungfish could not read the version of salmon from its environment at "), words)
        XCTAssertTrue(words.hasSuffix("Install the RNA-Seq Analysis pack again, on the Packs tab of Plugin Manager.\n"), words)
    }
}
