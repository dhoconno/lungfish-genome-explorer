// FASTQRunLogPlainLinesTests.swift - The Log of a FASTQ dialog run holds the CLI's plain lines
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-3, row DEMUX-LOG-DROPS-CLI-PLAIN-LINES. The dialog's runner reads the lines of `lungfish-cli` and
// told the Log only the events of the stream the leaf's row names. `fastq demultiplex` is a text-only leaf, so none of
// its lines reached the Log and a person who compared the Log with the terminal found the summary missing. A line that
// is no event is the CLI's own words and goes to the Log at the information level.
//
// Each case runs the real runner against a shell stand-in for `lungfish-cli`. Nothing here needs a real tool.

import Foundation
import Synchronization
import XCTest
@testable import LungfishApp
import LungfishKit
import LungfishTestSupport
import LungfishWorkflow

final class FASTQRunLogPlainLinesTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "fastq-run-log-plain-lines")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(scratch)
    }

    /// The summary of `fastq demultiplex`, whose row names no events, reaches the Log line by line, in order, at the
    /// information level. A blank line is no words and stays out.
    func testThePlainSummaryLinesOfATextLeafReachTheLog() async throws {
        let told = try await run(leaf: ["fastq", "demultiplex"], script: """
            printf '%s\\n' '' '--- Demultiplexing Summary ---' 'Kit: TruSeq' 'Input reads: 1000' >&2
            printf '%s\\n' 'Assigned: 990 (99.0%)' '  D701: 600 reads' >&2
            """)
        XCTAssertEqual(
            told.log.map { $0.message },
            ["--- Demultiplexing Summary ---", "Kit: TruSeq", "Input reads: 1000", "Assigned: 990 (99.0%)", "  D701: 600 reads"],
            "the Log of a demultiplex run is missing the CLI's summary lines"
        )
        XCTAssertEqual(Set(told.log.map { $0.level }), [.info], "plain lines are information")
        XCTAssertEqual(told.progress, [], "a plain line is no progress text")
    }

    /// A leaf that does name events keeps them apart. The event goes to the progress callback and not to the Log as a
    /// line, and the plain lines on either stream, which the reader dropped, reach the Log.
    func testPlainLinesBesideTheEventsOfAnEventLeafReachTheLogAndTheEventsDoNot() async throws {
        let told = try await run(leaf: try leaf(speakingOn: .standardOutput), script: """
            printf '%s\\n' '{"event":"progress","progress":0.5,"message":"an event"}'
            printf '%s\\n' 'a plain line on standard output'
            printf '%s\\n' 'a plain line on standard error' >&2
            """)
        XCTAssertEqual(told.progress, ["an event"], "the event is still told as progress")
        XCTAssertEqual(
            Set(told.log.map { $0.message }), ["a plain line on standard output", "a plain line on standard error"],
            "the plain lines of an event leaf are missing from the Log"
        )
    }

    /// A caller with no log handler is told nothing of the plain lines, as before, so no plain line becomes its progress.
    func testACallerWithNoLogHandlerIsToldNoPlainLine() async throws {
        let cli = try writeCLI("printf '%s\\n' 'Input reads: 1000' >&2")
        var told: [String] = []
        let box = Mutex<[String]>([])
        _ = try await LungfishCLIProcessRunner(cliURLProvider: { cli }).run(
            invocation: FASTQCLIInvocation(subcommand: "fastq demultiplex", arguments: []),
            outputDirectory: scratch,
            progress: { _, message in box.withLock { $0.append(message) } }
        )
        told = box.withLock { $0 }
        XCTAssertEqual(told, [])
    }

    // MARK: - Stand-ins

    private struct Told {
        var log: [(level: OperationLogLevel, message: String)] = []
        var progress: [String] = []
    }

    /// What the dialog is told by a run of `script` as `leaf`, with a log handler.
    private func run(leaf: [String], script: String) async throws -> Told {
        let cli = try writeCLI(script)
        let log = Mutex<[(level: OperationLogLevel, message: String)]>([])
        let progress = Mutex<[String]>([])
        _ = try await LungfishCLIProcessRunner(cliURLProvider: { cli }).run(
            invocation: FASTQCLIInvocation(subcommand: leaf[0], arguments: Array(leaf.dropFirst())),
            outputDirectory: scratch,
            logHandler: { level, message in log.withLock { $0.append((level, message)) } },
            progress: { _, message in progress.withLock { $0.append(message) } }
        )
        return Told(log: log.withLock { $0 }, progress: progress.withLock { $0 })
    }

    /// The first leaf of the contract table whose row names events on `channel`.
    private func leaf(speakingOn channel: CLIEventContract.Channel) throws -> [String] {
        let path = CLIEventContractTable.entries.keys.sorted().first { path in
            if case .events(_, let rowChannel)? = CLIEventContractTable.entries[path] { return rowChannel == channel }
            return false
        }
        return try XCTUnwrap(path, "the table has a leaf with events on \(channel)").split(separator: " ").map(String.init)
    }

    private func writeCLI(_ script: String) throws -> URL {
        let cli = scratch.appendingPathComponent("lungfish-cli-\(UUID().uuidString)")
        try "#!/bin/sh\n\(script)\n".write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        return cli
    }
}
