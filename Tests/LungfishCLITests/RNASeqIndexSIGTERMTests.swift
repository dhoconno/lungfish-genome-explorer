// RNASeqIndexSIGTERMTests.swift - How a SIGTERM ends `rnaseq index` (backlog-zero wave 2 lane X5-6)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// RNASEQ-INDEX-NO-CANCEL-SCOPE. The Operations panel stops a command with SIGTERM. `rnaseq index` had no `SIGTERMCancellation`
// scope, so the CLI-wide handler (`CLITerminationSignals`) stopped salmon and ended the command by signal 15. The build never
// reached the catch that removes its stage, so the stage stayed in the cache until the next build swept it, and the status was
// no 125. The built CLI runs against a stand-in salmon. The first test holds the key of the index, as a second build of the
// same index does, so the command waits inside `ensure` before it reads the Mac, and it needs no free room. The second test
// has salmon wait inside the build, which needs the room the command checks for (16.6 GB of memory and 64 GB of free disk)
// and skips on a Mac without it.

import Darwin
import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

final class RNASeqIndexSIGTERMTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = try TestTempDirectory.make(prefix: "rnaseq-index-sigterm").resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(base)
    }

    private static let cancelledWords = "The index build was cancelled. No index was written."
    private static let waitingWords = "Another Lungfish run is building the salmon index"

    /// Each stage a build holds under the cache of `storage`.
    private func stages(under storage: URL) -> [String] {
        SIGTERMPinSupport.relativePaths(under: storage.appendingPathComponent(SalmonIndexCache.folderName, isDirectory: true))
            .filter { $0.contains(".creating-") }
    }

    /// Starts the built CLI with its standard error in `file`, which the test reads while the command runs. The shell replaces
    /// itself with the CLI, so the run's process is the CLI.
    private func launchCLI(_ arguments: [String], standardErrorIn file: URL) throws -> CLISIGTERMHarness.Run {
        guard let cli = CLISIGTERMHarness.cliBinaryURL(for: Self.self) else {
            throw XCTSkip("Inject LUNGFISH_CLI with the resolved swiftbuild product or build it beside the test bundle")
        }
        return try CLISIGTERMHarness.launch(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "exec \"$0\" \"$@\" 2>\"$INDEX_STDERR\"", cli.path] + arguments,
            environment: CLISIGTERMHarness.childEnvironment(overriding: ["INDEX_STDERR": file.path]),
            workingDirectory: base)
    }

    /// A SIGTERM while the command waits for another build of the same index cancels it. It exits 125 inside the grace, says it
    /// was cancelled, starts no salmon and leaves no stage and no index.
    func testSIGTERMWhileTheCommandWaitsForTheKeyCancelsItAndExits125() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: base)
        let id = try ReferenceSetManifest.load(from: set).id
        let ran = base.appendingPathComponent("salmon.ran")
        try RNASeqIndexFailedBuildExitTests.installSalmon(under: storage, script: "#!/bin/sh\necho ran > '\(ran.path)'\nexit 1\n")
        let holder = SalmonIndexCache(
            storageRoot: storage, host: RunFitHostFacts(physicalMemoryBytes: Int64(clamping: ProcessInfo.processInfo.physicalMemory)))
        let key = SalmonIndexKey(setID: id, salmonVersion: "2.11.0", k: 31, decoys: .genome)
        let unlock = try await holder.lockKey(key)
        defer { unlock() }

        let errorFile = base.appendingPathComponent("stderr.txt")
        let cli = try launchCLI(["rnaseq", "index", "--set", id, "--storage-root", storage.path], standardErrorIn: errorFile)
        defer { cli.stop() }
        let waiting = await waitUntil(timeout: CLISIGTERMHarness.processWait, pollInterval: .milliseconds(20)) {
            ((try? String(contentsOf: errorFile, encoding: .utf8)) ?? "").contains(Self.waitingWords)
        }
        guard waiting else {
            let stop = await CLISIGTERMHarness.cancel(cli, timeout: .seconds(5))
            return XCTFail("The command never waited for the key.\(stop.diagnostics)")
        }

        let stop = await CLISIGTERMHarness.cancel(cli)

        CLISIGTERMHarness.assertCancelledExit(stop)
        CLISIGTERMHarness.assertNoProcessLeft(stop)
        let words = (try? String(contentsOf: errorFile, encoding: .utf8)) ?? ""
        XCTAssertTrue(words.contains(Self.cancelledWords), "the command says it was cancelled: \(words)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ran.path), "salmon never started")
        XCTAssertEqual(stages(under: storage), [], "no stage was made")
        XCTAssertFalse(FileManager.default.fileExists(atPath: holder.folder(for: key).path), "no index was published")
    }

    /// A SIGTERM while salmon builds cancels the build. The command exits 125 inside the grace, salmon stops with it, the stage
    /// is removed and no index is published.
    func testSIGTERMWhileSalmonRunsCancelsTheBuildStopsSalmonAndLeavesNoStage() async throws {
        let (storage, set) = try await RNASeqIndexPlanCommandTests.builtSet(in: base)
        let id = try ReferenceSetManifest.load(from: set).id
        try RNASeqIndexFailedBuildExitTests.requireRoomForABuild(under: storage)
        let pidFile = base.appendingPathComponent("salmon.pid")
        try RNASeqIndexFailedBuildExitTests.installSalmon(
            under: storage, script: "#!/bin/sh\necho $$ > '\(pidFile.path)'\nexec sleep 120\n")

        let cli = try CLISIGTERMHarness.launchCLI(
            ["rnaseq", "index", "--set", id, "--storage-root", storage.path, "--quiet"], workingDirectory: base, testClass: Self.self)
        defer { cli.stop() }
        guard let salmonPID = await CLISIGTERMHarness.waitForProcessID(in: pidFile) else {
            let stop = await CLISIGTERMHarness.cancel(cli, timeout: .seconds(5))
            return XCTFail("The command never started salmon.\(stop.diagnostics)")
        }
        XCTAssertFalse(stages(under: storage).isEmpty, "the build has made its stage by the time salmon runs")

        let stop = await CLISIGTERMHarness.cancel(cli)

        CLISIGTERMHarness.assertCancelledExit(stop)
        CLISIGTERMHarness.assertNoProcessLeft(stop)
        XCTAssertTrue(stop.tree.contains(salmonPID), "salmon belongs to the CLI's tree \(stop.tree)")
        XCTAssertEqual(stages(under: storage), [], "the stage is gone: \(stages(under: storage))")
        XCTAssertTrue(stop.standardError.contains(Self.cancelledWords), "the command says it was cancelled: \(stop.standardError)")
        let key = SalmonIndexKey(setID: id, salmonVersion: "2.11.0", k: 31, decoys: .genome)
        let cache = SalmonIndexCache(storageRoot: storage, host: RunFitHostFacts(physicalMemoryBytes: 0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.folder(for: key).path), "no index was published")
    }
}
