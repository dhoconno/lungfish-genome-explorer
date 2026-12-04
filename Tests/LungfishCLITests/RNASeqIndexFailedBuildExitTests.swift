// RNASeqIndexFailedBuildExitTests.swift - What `rnaseq index` exits with when salmon runs and fails
// (backlog-zero wave 2 lane X5-6, RNASEQ-INDEX-FAILED-BUILD-EXIT-3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// One exit rule (ruling ARCH binds 4, and the manager's ruling at landing 40 on ADDING-AN-OPERATION.md:186, "a failure exits
// 64"): a refused input exits 3, a missing tool 126 and a run that started and failed 64. A salmon that exits 1 ended
// `rnaseq index` as a refused input (exit 3), and the lane first made it exit 1. The command reads this Mac before it starts
// salmon, 16.6 GB of memory and 64 GB of free disk, and no test can lend it a roomier one, so a Mac that would refuse the
// build skips the test.

import ArgumentParser
import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqIndexFailedBuildExitTests: XCTestCase {
    private var root: URL!
    private var savedRoot: String?

    override func setUp() async throws {
        savedRoot = ProcessInfo.processInfo.environment["LUNGFISH_STORAGE_ROOT"]
        root = try TestTempDirectory.make(prefix: "rnaseq-index-failed-build").resolvingSymlinksInPath()
        await NativeToolRunner.shared.clearCache()
    }

    /// `--storage-root` sets `LUNGFISH_STORAGE_ROOT` in the process, which is also where salmon is looked for.
    override func tearDown() async throws {
        if let savedRoot { setenv("LUNGFISH_STORAGE_ROOT", savedRoot, 1) } else { unsetenv("LUNGFISH_STORAGE_ROOT") }
        await NativeToolRunner.shared.clearCache()
        TestTempDirectory.cleanup(root)
    }

    /// A stand-in salmon in the managed conda root under `storage`, with the conda-meta record that names its version.
    static func installSalmon(under storage: URL, script: String) throws {
        let environment = storage.appendingPathComponent("conda/envs/salmon", isDirectory: true)
        try SIGTERMPinSupport.writeExecutable(script, at: environment.appendingPathComponent("bin/salmon"))
        let meta = environment.appendingPathComponent("conda-meta", isDirectory: true)
        try FileManager.default.createDirectory(at: meta, withIntermediateDirectories: true)
        try Data(#"{"name":"salmon","version":"2.11.0","build":"h0_0"}"#.utf8).write(to: meta.appendingPathComponent("salmon-2.11.0-h0_0.json"))
    }

    /// Skips unless this Mac passes the check the command makes before it starts salmon, with the command's own figures.
    static func requireRoomForABuild(under storage: URL) throws {
        let need = SalmonIndexNeed.need(diskFolder: storage.appendingPathComponent(SalmonIndexCache.folderName, isDirectory: true))
        let host = RunFitHostFacts(physicalMemoryBytes: Int64(clamping: ProcessInfo.processInfo.physicalMemory))
        switch RunFitPreflight.verdict(need: need, host: host, freeSpace: RunFitPreflight.volumeFreeSpace) {
        case .enough, .unreadable:
            return
        case .tooLittleMemory, .tooLittleDisk:
            throw XCTSkip("rnaseq index refuses a Mac with under 16.6 GB of memory or 64 GB of free disk before it starts salmon")
        }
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

    func testASalmonThatExitsOneEndsAsAFailureAndLeavesNoStage() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id
        try Self.requireRoomForABuild(under: storage)
        try Self.installSalmon(under: storage, script: "#!/bin/sh\necho 'salmon stand-in: the index build failed' >&2\nexit 1\n")

        let (words, thrown) = try await runIndex(set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.workflowError.exitCode, "ended with \(String(describing: thrown))\n\(words)")
        XCTAssertTrue(words.hasPrefix("Error: salmon index stopped with exit status 1 and Lungfish published nothing."), words)
        XCTAssertTrue(words.contains("salmon stand-in: the index build failed"), "the last lines of salmon are in the words: \(words)")
        let cache = storage.appendingPathComponent(SalmonIndexCache.folderName, isDirectory: true)
        XCTAssertEqual(
            SIGTERMPinSupport.relativePaths(under: cache).filter { $0.contains(".creating-") }, [],
            "the failed build removed its stage")
    }

    /// RNASEQ-INDEX-OOM-KILL-EXIT-3. A salmon the Mac stops with SIGKILL, as macOS stops a process when memory runs out, is a
    /// build that failed, so the command exits 64 in the memory words. It exited 3, the code of a refused input.
    func testASalmonTheMacKillsEndsAsAFailureInTheMemoryWords() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id
        try Self.requireRoomForABuild(under: storage)
        try Self.installSalmon(under: storage, script: "#!/bin/sh\nkill -9 $$\n")

        let (words, thrown) = try await runIndex(set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.workflowError.exitCode, "ended with \(String(describing: thrown))\n\(words)")
        XCTAssertTrue(
            words.hasPrefix("Error: salmon index stopped before it finished, most likely because the Mac ran out of memory."), words)
        XCTAssertTrue(words.contains("Close other apps and run the same command again"), words)
        let cache = storage.appendingPathComponent(SalmonIndexCache.folderName, isDirectory: true)
        XCTAssertEqual(
            SIGTERMPinSupport.relativePaths(under: cache).filter { $0.contains(".creating-") }, [],
            "the killed build removed its stage")
    }
}
