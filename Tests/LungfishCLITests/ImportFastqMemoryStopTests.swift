// ImportFastqMemoryStopTests.swift - A memory stop of import fastq removes the import's staging before the stop returns
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Review X10-3, SF1. `FASTQImportRun` registers a cleanup with `CLIMemoryGuard`, so a memory stop cancels the import as a
// SIGTERM does and waits for it (MEM-GUARD-STOP-SKIPS-IMPORT-CLEANUP). This pins that wiring: the hidden staging bundle and
// the workspace are gone when the stop returns, and the run ends with the guard's status and no second failure line.

import ArgumentParser
import Foundation
import XCTest
import LungfishWorkflow
@testable import LungfishCLI

final class ImportFastqMemoryStopTests: XCTestCase {
    /// Records the failure lines. When the statistics step ends it runs a stop as the guard's live sink does, and holds the
    /// import there until the stop's cancel lands.
    private final class Recorder: FASTQImportReporting, @unchecked Sendable {
        private let lock = NSLock()
        private var failures: [String] = []
        private var kept: [String]?
        private var stopStarted = false
        private let project: URL
        private let stopReturned: XCTestExpectation

        init(project: URL, stopReturned: XCTestExpectation) {
            self.project = project
            self.stopReturned = stopReturned
        }

        var failed: [String] { lock.withLock { failures } }
        /// What the project held the moment the stop returned, or nil when no stop ran.
        var leftovers: [String]? { lock.withLock { kept } }

        func text(_ line: String) {}
        func pairingNotice(sample: String, message: String) {}
        func log(_ event: ImportLogEvent) {
            guard case .stepComplete(_, let step, _) = event, step == "Compute statistics" else { return }
            let first = lock.withLock { () -> Bool in
                defer { stopStarted = true }
                return !stopStarted
            }
            guard first else { return }
            DispatchQueue.global().async {
                CLIMemoryGuard.runStopCleanup()  // what the guard's live sink runs
                self.setLeftovers(Self.leftovers(in: self.project))  // recorded the moment the stop returns, before it would exit
                self.stopReturned.fulfill()
            }
            let deadline = Date().addingTimeInterval(5)
            while !Task.isCancelled, Date() < deadline { sched_yield() }  // hold the import here until the stop's cancel lands
        }
        func fail(_ message: String, detail: String?, exitCode: CLIExitCode) -> ExitCode {
            lock.withLock { failures.append(message) }
            return exitCode.exitCode
        }
        func failedEvent(_ message: String) { lock.withLock { failures.append(message) } }

        private func setLeftovers(_ entries: [String]) { lock.withLock { kept = entries } }

        /// Every entry of `Imports`, and the `fastq-import-` workspaces of `.tmp`, as `FASTQBatchImporterCancellationTests`
        /// reads them.
        static func leftovers(in project: URL) -> [String] {
            let imports = project.appendingPathComponent("Imports", isDirectory: true)
            let importEntries = (try? FileManager.default.contentsOfDirectory(atPath: imports.path)) ?? []
            let temp = project.appendingPathComponent(".tmp", isDirectory: true)
            let workspaces = ((try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? [])
                .filter { $0.hasPrefix("fastq-import-") }
            return importEntries + workspaces
        }
    }

    /// Two reads of a paired run, as `FASTQBatchImporterCancellationTests.writeRun` writes them.
    private func writeRun(_ run: String, in root: URL) throws -> [URL] {
        let folder = root.appendingPathComponent("download-\(run)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try [("_1", "ACGTACGT"), ("_2", "TTGGCCAA")].map { suffix, bases in
            let url = folder.appendingPathComponent("\(run)\(suffix).fastq")
            let text = (1...4).map { "@\(run).\($0) \($0) length=8\n\(bases)\n+\nIIIIIIII\n" }.joined()
            try Data(text.utf8).write(to: url)
            return url
        }
    }

    func testAMemoryStopMidImportRemovesTheStagingBeforeTheStopReturnsAndEndsWithTheGuardStatus() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("import-fastq-memory-stop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("P.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let files = try writeRun("SRR9100009", in: root)
        addTeardownBlock { _ = CLIMemoryGuard.endStopCleanup() }

        let stopReturned = expectation(description: "the stop returned")
        let recorder = Recorder(project: project, stopReturned: stopReturned)
        var run = FASTQImportRun(input: files.map(\.path), samplesheet: nil, project: project.path)
        run.platform = "illumina"
        run.qualityBinning = "none"
        run.noOptimizeStorage = true
        run.threads = 1
        run.quiet = true

        do {
            _ = try await run.run(reporter: recorder, cancellation: .followsCallingTask)
            XCTFail("a memory stop ends the import")
        } catch let code as ExitCode {
            XCTAssertEqual(code, ExitCode(CLIMemoryGuard.exitStatus))
        }
        await fulfillment(of: [stopReturned], timeout: 10)
        XCTAssertEqual(recorder.failed, [], "the guard's words stand alone, with no Import cancelled line")
        XCTAssertEqual(recorder.leftovers, [], "no .building- folder and no fastq-import- workspace once the stop returned")
        XCTAssertFalse(CLIMemoryGuard.endStopCleanup(), "the run ended its registration")
    }
}
