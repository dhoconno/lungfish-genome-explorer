// RNASeqReferenceSetSIGTERMTests.swift - How a SIGTERM ends `rnaseq reference-set` (backlog-zero lane W4-4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// REFSET-NO-CANCEL-SCOPE. The Operations panel stops a command with SIGTERM. Until this lane `rnaseq reference-set` had no
// `SIGTERMCancellation` scope, so the CLI-wide handler (`CLITerminationSignals`) stopped gffread and ended the command by
// signal 15. The build never reached its cleanup, so its stage stayed in the sets folder until the next build swept it, and
// the exit status was no 125. The built CLI runs against a stand-in gffread that writes its process ID and waits, so the
// command is known to be at work, with its stage made, when the signal arrives. No real tool is needed.

import Darwin
import Foundation
import LungfishTestSupport
import XCTest

final class RNASeqReferenceSetSIGTERMTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = try TestTempDirectory.make(prefix: "refset-sigterm").resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(base)
    }

    /// A SIGTERM while gffread runs cancels the build. The command exits 125 inside the grace, gffread stops with it, the
    /// stage is removed and no set is published.
    func testSIGTERMCancelsASetBuildStopsGffreadAndLeavesNoStage() async throws {
        let root = base.appendingPathComponent("root", isDirectory: true)
        let pidFile = base.appendingPathComponent("gffread.pid")
        try SIGTERMPinSupport.writeExecutable(
            """
            #!/bin/sh
            if [ "$1" = "--version" ]; then echo 0.12.9; exit 0; fi
            echo $$ > '\(pidFile.path)'
            exec sleep 120
            """,
            at: root.appendingPathComponent("conda/envs/gffread/bin/gffread")
        )
        let genome = base.appendingPathComponent("genome.fa")
        try Data(">chr1\n\(String(repeating: "ACGTACGTAC", count: 4))\n".utf8).write(to: genome)
        let annotation = base.appendingPathComponent("genes.gtf")
        try Data("chr1\tt\texon\t1\t4\t.\t+\t.\tgene_id \"G1\"; transcript_id \"T1\";\n".utf8).write(to: annotation)
        let sets = root.appendingPathComponent("rnaseq-reference-sets", isDirectory: true)

        let cli = try CLISIGTERMHarness.launchCLI(
            [
                "rnaseq", "reference-set", "--genome", genome.path, "--annotation", annotation.path, "--species", "S",
                "--assembly", "A", "--annotation-source", "X", "--annotation-release", "1", "--storage-root", root.path,
                "--quiet",
            ],
            workingDirectory: base,
            testClass: Self.self
        )
        defer { cli.stop() }
        guard let gffreadPID = await CLISIGTERMHarness.waitForProcessID(in: pidFile) else {
            let stop = await CLISIGTERMHarness.cancel(cli, timeout: .seconds(5))
            return XCTFail("The command never started gffread.\(stop.diagnostics)")
        }
        XCTAssertFalse(
            SIGTERMPinSupport.relativePaths(under: sets).isEmpty,
            "the build has made its stage by the time gffread runs: \(SIGTERMPinSupport.relativePaths(under: sets))"
        )

        let stop = await CLISIGTERMHarness.cancel(cli)

        CLISIGTERMHarness.assertCancelledExit(stop)
        CLISIGTERMHarness.assertNoProcessLeft(stop)
        XCTAssertTrue(stop.tree.contains(gffreadPID), "gffread belongs to the CLI's tree \(stop.tree)")
        XCTAssertEqual(
            SIGTERMPinSupport.relativePaths(under: sets), [],
            "the stage is gone and no set was published: \(SIGTERMPinSupport.relativePaths(under: sets))"
        )
        XCTAssertTrue(
            stop.standardError.contains("The reference set build was cancelled. No set was written."),
            "the command says it was cancelled: \(stop.standardError)"
        )
    }
}
