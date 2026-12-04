// RNASeqQuantExitCodeTests.swift - What `rnaseq quant` exits with on a damaged set, on a Mac with no salmon and on a
// failed run (backlog-zero 2026-11-29 lanes W3-2, RNASEQ-EXIT-CODES-DAMAGED-SET, and W3A-12, RNASEQ-QUANT-FAILED-RUN-EXIT-3)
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
        try await Self.runQuant(
            root.appendingPathComponent("sample.lungfishfastq", isDirectory: true),
            project: root.appendingPathComponent("project.lungfish", isDirectory: true), set: id, storage: storage)
    }

    /// A stand-in published index of the set, keyed to the salmon 2.11.0 that `installSalmon` writes, in the cache's layout,
    /// as `SalmonPlanTests.publishIndex` writes it.
    static func publishIndex(setID: String, storage: URL) throws {
        let key = SalmonIndexKey(setID: setID, salmonVersion: "2.11.0", k: 31, decoys: .genome)
        let folder = SalmonIndexCache(storageRoot: storage, host: RunFitHostFacts(physicalMemoryBytes: 0)).folder(for: key)
        let index = folder.appendingPathComponent("index", isDirectory: true)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
        try Data("{\"k\": 31}\n".utf8).write(to: index.appendingPathComponent("info.json"))
        let file = SalmonIndexKeyFile(
            schemaVersion: 1, setID: setID, salmonVersion: "2.11.0", k: 31, decoys: .genome,
            referenceSetSHA256: String(repeating: "c", count: 64), salmonBuild: "salmon-2.11.0-h0_0",
            argv: ["index"], indexSeqHash: "seq1", indexNameHash: "name1", indexDecoySeqHash: "dseq1", indexDecoyNameHash: "dname1")
        try JSONEncoder().encode(file).write(to: folder.appendingPathComponent(SalmonIndexKeyFile.filename))
    }

    /// Skips unless this Mac passes the check quant makes before it starts salmon, with the command's own figures.
    static func requireRoomForAQuant(in project: URL) throws {
        let need = SalmonQuantNeed.need(splitBytes: 0, diskFolder: project)
        let host = RunFitHostFacts(physicalMemoryBytes: Int64(clamping: ProcessInfo.processInfo.physicalMemory))
        switch RunFitPreflight.verdict(need: need, host: host, freeSpace: RunFitPreflight.volumeFreeSpace) {
        case .enough, .unreadable:
            return
        case .tooLittleMemory, .tooLittleDisk:
            throw XCTSkip("rnaseq quant refuses a Mac with too little memory or free disk for salmon before it starts salmon")
        }
    }

    /// Runs `rnaseq quant <bundle> --project <project> --set <id> --storage-root <storage>` and `extra`, and returns what it
    /// wrote to standard error and what it ended with.
    static func runQuant(
        _ bundle: URL, project: URL, set id: String, storage: URL, extra: [String] = []
    ) async throws -> (words: String, thrown: (any Error)?) {
        let command = try RNASeqCommand.QuantSubcommand.parse(
            [bundle.path, "--project", project.path, "--set", id, "--storage-root", storage.path] + extra)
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

    /// RNASEQ-QUANT-FAILED-RUN-EXIT-3. A salmon that starts on the reads and exits 1 is a run that failed, so quant exits 64,
    /// the contract's failure exit, as a failed index build does. It exited 3, the code of a refused input.
    func testASalmonThatExitsOneDuringQuantEndsAsAFailure() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: root)
        let id = try ReferenceSetManifest.load(from: set).id
        try RNASeqIndexFailedBuildExitTests.installSalmon(
            under: storage, script: "#!/bin/sh\necho 'salmon stand-in: the quant failed' >&2\nexit 1\n")
        try Self.publishIndex(setID: id, storage: storage)
        let fixtures = try ReadSetFixtures(in: root)
        try Self.requireRoomForAQuant(in: fixtures.projectURL)

        let (words, thrown) = try await Self.runQuant(fixtures.interleavedRoot, project: fixtures.projectURL, set: id, storage: storage)
        XCTAssertEqual(thrown as? ExitCode, CLIExitCode.workflowError.exitCode, "ended with \(String(describing: thrown))\n\(words)")
        XCTAssertTrue(words.hasPrefix("Error: salmon stopped with exit status 1 on sample interleaved:"), words)
        XCTAssertTrue(words.contains("salmon stand-in: the quant failed"), words)
    }
}
