// ImportFastqE2ETests+SIGINT.swift - Ctrl-C cancels `import fastq` as SIGTERM does, then ends it by SIGINT
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Darwin
import Foundation
import LungfishCore
import LungfishTestSupport
import LungfishWorkflow

/// CLI-SIGINT-NOT-CANCEL (backlog-zero lane W3D-9). Ctrl-C in a terminal sends SIGINT to `lungfish-cli` alone, since
/// each tool runs in a process group of its own. While a command's cancel scope runs, SIGINT cancels it as SIGTERM
/// does, so its cleanup removes the staging bundle. The command then ends by SIGINT, so a shell sees status 130 and a
/// loop that runs the command stops. Before the fix the CLI-wide handler stopped the tools and ended the CLI by SIGINT
/// with no cleanup, and the staging bundle stayed in the project.
///
/// The adopt of one returned folder starts one tool, the `seqkit head` that samples the reads, while its staging
/// bundle sits in `Imports`. The stand-in seqkit writes its process ID and waits, so the import is known to be at work
/// when the signal arrives. The test starts the CLI with `Process`, which reports how the CLI ended, and sends SIGINT
/// to that process alone, as a terminal's Ctrl-C reaches it. It lives in ImportFastqE2ETests, which the gate runs
/// serially in the integration tier with the other process suites.
extension ImportFastqE2ETests {

    func testSIGINTCancelsTheImportRemovesItsStagingBundleAndEndsBySIGINT() async throws {
        guard let cli = CLISIGTERMHarness.cliBinaryURL(for: Self.self) else {
            throw XCTSkip("Inject LUNGFISH_CLI with the resolved swiftbuild product or build it beside the test bundle")
        }
        let root = try TestTempDirectory.make(prefix: "import-fastq-sigint")
        defer { TestTempDirectory.cleanup(root) }
        let returned = try ExecutorReturnedFolder.make(root: root, clumping: .bbtools)
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let seqkitPIDFile = root.appendingPathComponent("seqkit.pid")
        let condaRoot = root.appendingPathComponent("conda", isDirectory: true)
        try SIGTERMPinSupport.writeExecutable(
            """
            #!/bin/sh
            case "$*" in
              *version*) echo "v2.10.0"; exit 0 ;;
            esac
            echo $$ > '\(seqkitPIDFile.path)'
            exec sleep 120
            """,
            at: condaRoot.appendingPathComponent("envs/seqkit/bin/seqkit")
        )
        let standardOutput = root.appendingPathComponent("stdout.txt")
        let standardError = root.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: standardOutput.path, contents: Data())
        FileManager.default.createFile(atPath: standardError.path, contents: Data())

        let process = Process()
        process.executableURL = cli
        process.arguments = ["import", "fastq", returned.folder.path, "--adopt", "--project", project.path, "--format", "json"]
        process.environment = CLISIGTERMHarness.childEnvironment(overriding: ["LUNGFISH_CONDA_ROOT": condaRoot.path])
        process.currentDirectoryURL = root
        process.standardOutput = try FileHandle(forWritingTo: standardOutput)
        process.standardError = try FileHandle(forWritingTo: standardError)
        try process.run()
        // A failing run must not leave the CLI going. It stops only a CLI that still runs, by its own process ID.
        defer {
            if process.isRunning { process.terminate() }
        }
        let output = { () -> String in
            let out = (try? String(contentsOf: standardOutput, encoding: .utf8)) ?? ""
            let err = (try? String(contentsOf: standardError, encoding: .utf8)) ?? ""
            return "\nstdout: \(out)\nstderr: \(err)"
        }

        guard await CLISIGTERMHarness.waitForProcessID(in: seqkitPIDFile) != nil else {
            return XCTFail("The adopt never started seqkit head.\(output())")
        }
        let imports = project.appendingPathComponent("Imports", isDirectory: true)
        XCTAssertFalse(
            SIGTERMPinSupport.relativePaths(under: imports).isEmpty, "the adopt is staging its bundle when Ctrl-C arrives"
        )
        // The CLI's descendants, read before the signal, so the check below finds a tool the cancel left.
        let descendants = Array(CLISIGTERMHarness.processTree(of: process.processIdentifier).dropFirst())

        kill(process.processIdentifier, SIGINT)
        let exited = await waitUntil(timeout: CLISIGTERMHarness.processWait) { !process.isRunning }
        XCTAssertTrue(exited, "Ctrl-C ends the command.\(output())")
        guard exited else { return }

        XCTAssertEqual(
            SIGTERMPinSupport.relativePaths(under: imports), [],
            "Ctrl-C runs the import's cleanup, which removes its staging bundle, as SIGTERM does.\(output())"
        )
        XCTAssertEqual(
            process.terminationReason, .uncaughtSignal,
            "a run that SIGINT cancelled ends by SIGINT, so a shell sees status 130.\(output())"
        )
        XCTAssertEqual(process.terminationStatus, SIGINT, "the CLI ends by signal 2.\(output())")
        XCTAssertTrue(output().contains("Adopt cancelled"), "the import says it was cancelled.\(output())")

        await waitUntil(timeout: CLISIGTERMHarness.processWait, pollInterval: .milliseconds(20)) {
            descendants.allSatisfy { !ProcessTreeTerminator.processExists(pid: $0) }
        }
        let left = descendants.filter { ProcessTreeTerminator.processExists(pid: $0) }
        for pid in left {
            kill(pid, SIGKILL)
        }
        XCTAssertEqual(left, [], "the cancel stopped every tool the import started")
    }
}
