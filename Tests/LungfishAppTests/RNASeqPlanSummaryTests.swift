// RNASeqPlanSummaryTests.swift - The summary line of an RNA-seq plan reaches the row's log (W4-2, RNASEQ-PLAN-SUMMARY-DROPPED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The bulk and 10x plan sheets run `lungfish-cli` with `--format json`, so the command prints its summary on one line of standard
// output. That line holds the memory, CPUs and disk the plan chose when the person left those fields empty. A shell script stands
// in for the command, so no real tool runs.

import Foundation
import XCTest
import os
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp

final class RNASeqPlanSummaryTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "rnaseq-plan-summary")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(scratch)
    }

    func testTheSummaryLineOnStandardOutputReachesTheLog() async throws {
        let summary = #"{"cpus":8,"memory":"16 GB","disk":"40 GB"}"#
        let script = scratch.appendingPathComponent("lungfish-cli")
        try "#!/bin/sh\nprintf '%s\\n' '\(summary)'\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let logged = OSAllocatedUnfairLock<[String]>(initialState: [])

        try await CLIRNASeqPlanRunner(cliURLProvider: { script }).run(
            argv: ["rnaseq", "quant", "--write-plan"], cancellation: CLIRunCancellation()
        ) { line in logged.withLock { $0.append(line) } }

        XCTAssertEqual(logged.withLock { $0 }, [summary], "the command's one summary line reaches the row's log")
    }
}
