// RNASeqQuantGzipSelectionMainThreadTests.swift - Selecting a gzipped FASTQ for the count pane runs no tool on the main thread
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import os
@testable import LungfishApp

/// RNASEQ-GZ-FASTQ-MAIN-THREAD-TOOL. The debug app traps a blocking ToolProcess call made on the main thread
/// (ToolProcessMainThreadGuard), and a packaged build pauses for the call's length instead. The recorder stands in for
/// the trap here, since a test process is never armed.
final class RNASeqQuantGzipSelectionMainThreadTests: XCTestCase {

    /// A project holding one FASTQ bundle whose reads are gzip, as an import leaves it.
    private func makeProjectWithGzipBundle() throws -> (project: URL, bundle: URL, reads: URL) {
        let project = try TestTempDirectory.make(prefix: "rnaseq-gz-selection")
        addTeardownBlock { TestTempDirectory.cleanup(project) }
        let bundle = project.appendingPathComponent("Sample A.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let plain = bundle.appendingPathComponent("reads.fastq")
        var text = ""
        for index in 0..<64 {
            text += "@A00123:8:H7KJ2DSXY:1:1101:\(1000 + index):1000 1:N:0:ACGTACGT\nACGTACGTACGTACGTACGT\n+\nIIIIIIIIIIIIIIIIIIII\n"
        }
        try text.write(to: plain, atomically: true, encoding: .utf8)
        // The test's own gzip, before the recorder starts, so it records nothing.
        let gzip = Process()
        gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gzip.arguments = ["-f", plain.path]
        try gzip.run()
        gzip.waitUntilExit()
        XCTAssertEqual(gzip.terminationStatus, 0)
        return (project, bundle, bundle.appendingPathComponent("reads.fastq.gz"))
    }

    /// Each blocking call the guard caught, with the stack that made it.
    private final class Caught: Sendable {
        private let entries = OSAllocatedUnfairLock<[(name: String, stack: [String])]>(initialState: [])

        func append(_ name: String) {
            let stack = Thread.callStackSymbols
            entries.withLock { $0.append((name, stack)) }
        }

        var names: [String] { entries.withLock { $0.map(\.name) } }

        var report: String {
            entries.withLock { list in
                list.map { "\($0.name)\n" + $0.stack.prefix(60).joined(separator: "\n") }.joined(separator: "\n----\n")
            }
        }
    }

    /// The Tools menu route: the selection opens the operations dialog on the count pane, which the window hosts.
    @MainActor
    func testOpeningTheCountPaneOnAGzipFastqRunsNoToolOnTheMainThread() async throws {
        let (project, _, reads) = try makeProjectWithGzipBundle()
        let caught = Caught()
        ToolProcessMainThreadGuard.record(into: { caught.append($0) })
        defer { ToolProcessMainThreadGuard.record(into: nil) }

        let inputs = AppDelegate.resolveFASTQOperationInputURLs(
            preferredInputURLs: [], selectedURLs: [reads], currentFASTQURL: nil)
        let state = FASTQOperationsDialogPresenter.makeState(
            selectedInputURLs: inputs, initialCategory: .rnaSeq, initialToolID: .rnaSeqQuant, projectURL: project)
        let host = NSHostingController(rootView: FASTQOperationDialog(
            state: state, primaryActionTitle: "Run", onCancel: {}, onRun: {}))
        host.view.frame = NSRect(x: 0, y: 0, width: 980, height: 700)
        host.view.layoutSubtreeIfNeeded()
        _ = state.readinessText
        _ = state.isRunEnabled
        await state.rnaSeqQuant.setsRead?.value
        host.view.layoutSubtreeIfNeeded()

        print("PROBE dialog caught:\n\(caught.report)")
        XCTAssertEqual(caught.names, [], "no blocking ToolProcess call ran on the main thread")
    }

    /// The document route: a selected `.fastq.gz` loads as a document on the main actor.
    @MainActor
    func testLoadingAGzipFastqDocumentRunsNoToolOnTheMainThread() async throws {
        let (_, _, reads) = try makeProjectWithGzipBundle()
        let caught = Caught()
        ToolProcessMainThreadGuard.record(into: { caught.append($0) })
        defer { ToolProcessMainThreadGuard.record(into: nil) }

        _ = try? await DocumentManager.shared.loadDocument(at: reads)

        print("PROBE document caught:\n\(caught.report)")
        XCTAssertEqual(caught.names, [], "no blocking ToolProcess call ran on the main thread")
    }
}
