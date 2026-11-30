// RNASeqQuantProgressRowTests.swift - The Count Reads per Gene row moves with each progress event the CLI prints
// (backlog-zero 2026-11-29 lane W3-2, RNASEQ-QUANT-NO-PROGRESS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishKitTestSupport
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishApp

/// The row set one detail line at the start and none after, so it showed no progress until the quant ended. A stand-in
/// CLI prints two progress events and the summary on standard output, and the row takes each event as an update.
@MainActor
final class RNASeqQuantProgressRowTests: XCTestCase {
    func testEachProgressEventOfTheCLIUpdatesTheRow() async throws {
        let folder = try TestTempDirectory.make(prefix: "rnaseq-quant-progress")
        defer { TestTempDirectory.cleanup(folder) }
        var made: [String] = []
        let emitter = CLIEventEmitter(enabled: true) { made.append($0) }
        emitter.emitProgress(0, message: "Counting sample 1 of 2: A")
        emitter.emitProgress(0.5, message: "Counting sample 2 of 2: B")
        let summary = #"{"index":"k31","result":"/tmp/quant-project/Analyses/rnaseq-1","samples":["A","B"],"setID":"s"}"#
        let cli = folder.appendingPathComponent("stand-in-cli")
        try ("#!/bin/bash\ncat <<'EOF'\n" + (made + [summary]).joined(separator: "\n") + "\nEOF\n")
            .write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)

        let request = RNASeqQuantRunRequest(
            bundleURLs: [URL(fileURLWithPath: "/tmp/quant-project/A.lungfishfastq"),
                         URL(fileURLWithPath: "/tmp/quant-project/B.lungfishfastq")],
            projectURL: URL(fileURLWithPath: "/tmp/quant-project"), setID: "s", k: 31, decoys: .genome, trim: false,
            polyGTrimming: false)
        let reporter = RecordingOperationReporter()
        let task = try XCTUnwrap(RNASeqQuantRoute.launch(
            request, operations: reporter, runner: CLIRNASeqQuantRunner(cliURLProvider: { cli })))
        await task.value

        let item = try XCTUnwrap(reporter.items.first)
        XCTAssertEqual(item.state, .completed, "\(item)")
        let updates = item.progressUpdates.map { "\($0.progress.map { String($0) } ?? "nil") \($0.detail)" }
        XCTAssertEqual(updates, ["0.0 Counting 2 samples against s", "0.0 Counting sample 1 of 2: A",
                                 "0.5 Counting sample 2 of 2: B"])
        XCTAssertFalse(item.logs.contains { $0.message.contains("\"progress\"") }, "\(item.logs)")
    }
}
