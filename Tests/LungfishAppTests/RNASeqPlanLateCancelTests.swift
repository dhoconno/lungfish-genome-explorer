// RNASeqPlanLateCancelTests.swift - A Cancel after the plan command exited 0 does not undo its plan (W4-2, RNASEQ-PLAN-CANCEL-AFTER-EXIT-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The row of a cancelled plan says "No plan folder was written", which is true when the command stopped before it finished. A
// command that exited 0 had written its folder, so a Cancel that arrived while it ended must not turn that into a cancel. A shell
// script that ignores SIGTERM and exits 0 stands in for the command, so no real tool runs.

import Foundation
import XCTest
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp

final class RNASeqPlanLateCancelTests: XCTestCase {
    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "rnaseq-plan-late-cancel")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(scratch)
    }

    func testACancelAskedForWhileACommandThatExitsZeroEndsDoesNotUndoItsPlan() async throws {
        let script = scratch.appendingPathComponent("lungfish-cli")
        try "#!/bin/sh\ntrap '' TERM\nprintf '%s\\n' 'Plan written' >&2\nexit 0\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let cancellation = CLIRunCancellation()

        var thrown: Error?
        do {
            try await CLIRNASeqPlanRunner(cliURLProvider: { script }).run(
                argv: ["rnaseq", "quant", "--write-plan"], cancellation: cancellation
            ) { _ in cancellation.cancel() }
        } catch {
            thrown = error
        }

        XCTAssertNil(thrown, "a command that exited 0 wrote its folder, so a late Cancel must not say that no plan folder was written")
    }
}
