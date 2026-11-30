// EsVirituKilledBySignalTests.swift - A micromamba the Mac ended with SIGKILL reads as a memory stop
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// MEM-STOP-WORDS (d). When macOS ends `micromamba run` itself with SIGKILL, the status the run reports is the signal's
// number, 9, not the 137 a wrapper reports for a killed child. The pipeline passes how the launch ended, so that run
// reads as a memory stop, and a tool that exits with status 9 keeps its own words. The stand-in micromamba below
// prints EsViritu's step line and then ends itself. No EsViritu runs.

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

private struct KilledStandIn {
    let root: URL
    let condaManager: CondaManager
    let database: URL
    let input: URL

    /// A stand-in whose EsViritu run ends with `end`, a shell line such as `kill -KILL $$` or `exit 9`.
    init(end: String) throws {
        let fm = FileManager.default
        root = try TestTempDirectory.make(prefix: "esviritu-killed")
        database = root.appendingPathComponent("esviritu-db", isDirectory: true)
        try fm.createDirectory(at: database, withIntermediateDirectories: true)
        input = root.appendingPathComponent("reads.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: input, atomically: true, encoding: .utf8)
        let micromamba = root.appendingPathComponent("stand-in-micromamba")
        try Self.script.replacingOccurrences(of: "__END__", with: end)
            .write(to: micromamba, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: micromamba.path)
        condaManager = CondaManager(
            rootPrefix: root.appendingPathComponent("conda", isDirectory: true),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.0" }
        )
    }

    func remove() {
        TestTempDirectory.cleanup(root)
    }

    var config: EsVirituConfig {
        EsVirituConfig(
            inputFiles: [input], isPairedEnd: false, sampleName: "sample",
            outputDirectory: root.appendingPathComponent("Analyses/esviritu/sample", isDirectory: true),
            databasePath: database, threads: 2, readFormat: .unpaired
        )
    }

    /// The pipeline error the run throws. Any other end fails the test with what it was.
    func runError() async throws -> EsVirituPipelineError {
        let thrown: (any Error)?
        do {
            _ = try await EsVirituPipeline(condaManager: condaManager).detect(config: config)
            thrown = nil
        } catch {
            thrown = error
        }
        return try XCTUnwrap(thrown as? EsVirituPipelineError, "the run ended with \(String(describing: thrown))")
    }

    private static let script = #"""
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo "micromamba 2.0.0"; exit 0; fi
        [ "$1" = "run" ] || { echo "unexpected micromamba invocation: $*" >&2; exit 64; }
        shift
        if [ "$1" = "-n" ]; then shift; shift; fi
        tool="$1"; shift
        [ "$tool" = "EsViritu" ] || { echo "unexpected tool: $tool" >&2; exit 64; }
        if [ "$1" = "--version" ] || [ "$1" = "-v" ]; then echo "EsViritu 1.3.3"; exit 0; fi
        echo "2026-10-13 14:28:05,600 - INFO - Starting assembly_read_sharing_table..." >&2
        __END__
        """#
}

final class EsVirituKilledBySignalTests: XCTestCase {
    /// A micromamba ended by SIGKILL reports status 9. The run reads as the Mac running out of memory, with EsViritu's
    /// own next step, and keeps the step line it stopped in as its log tail.
    func testAMicromambaEndedBySignalNineReadsAsAMemoryStop() async throws {
        let standIn = try KilledStandIn(end: "kill -KILL $$")
        defer { standIn.remove() }
        let error = try await standIn.runError()
        let reason = try XCTUnwrap(error.killedReason, error.localizedDescription)
        XCTAssertTrue(
            reason.hasPrefix("EsViritu stopped before it finished, most likely because the Mac ran out of memory. "),
            reason
        )
        XCTAssertTrue(reason.hasSuffix(" " + EsVirituPipelineError.killedNextStep), reason)
        XCTAssertEqual(error.localizedDescription, reason)
        XCTAssertEqual(error.logTail?.contains("Starting assembly_read_sharing_table"), true, "\(String(describing: error.logTail))")
    }

    /// A tool that exits with status 9 on its own was not killed, so it keeps the words of a failed run.
    func testAnEsVirituThatExitsNineKeepsItsOwnWords() async throws {
        let standIn = try KilledStandIn(end: "exit 9")
        defer { standIn.remove() }
        let error = try await standIn.runError()
        XCTAssertNil(error.killedReason, error.localizedDescription)
        XCTAssertTrue(error.localizedDescription.hasPrefix("EsViritu failed with exit code 9: "), error.localizedDescription)
        XCTAssertNil(error.logTail)
    }
}
