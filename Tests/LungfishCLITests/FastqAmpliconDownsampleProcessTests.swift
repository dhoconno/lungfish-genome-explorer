// FastqAmpliconDownsampleProcessTests.swift - The four terminal states of fastq amplicon-downsample through the built CLI
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishCLI

/// The real transport (plan Lane detail, row L2): the built `lungfish-cli` with `--format json`, its NDJSON standard
/// output and its exit status. 0 with `complete`, 0 with a warning, 65 and 1 with `failed`, and 125 after SIGTERM with
/// the child and the scratch folder gone. minimap2 is a stand-in script in a temporary conda root, so the primer BED
/// route runs with no real tool. The suite is in `CLI_E2E_SUITES` of scripts/full-suite-gate.sh.
final class FastqAmpliconDownsampleProcessTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "amplicon-process")
        let bin = root.appendingPathComponent("conda/envs/minimap2/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("storage"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("work"), withIntermediateDirectories: true)
        // amp_1 spans 0 to 424 and amp_2 350 to 774 (FastqAmpliconDownsamplePrimerBEDTests).
        try """
        MN908947.3\t0\t24\tamp_1_LEFT_1\t1\t+
        MN908947.3\t400\t424\tamp_1_RIGHT_1\t1\t-
        MN908947.3\t350\t374\tamp_2_LEFT_1\t2\t+
        MN908947.3\t750\t774\tamp_2_RIGHT_1\t2\t-

        """.write(to: work("primers.bed"), atomically: true, encoding: .utf8)
        try ">MN908947.3\n\(String(repeating: "ACGT", count: 250))\n".write(to: work("reference.fasta"), atomically: true, encoding: .utf8)
        var reads = ""
        for index in 0..<4 {
            reads += "@read\(index) runid=standin read=\(index) ch=1\n\(String(repeating: "ACGTTGCA", count: 50))\n+\n"
                + String(repeating: "5", count: 400) + "\n"
        }
        try reads.write(to: work("reads.fastq"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    private func work(_ name: String) -> URL { root.appendingPathComponent("work/\(name)") }

    private var child: URL { work("child.lungfishfastq") }

    /// Writes the stand-in minimap2: `--version` answers, and a run does `body`.
    private func standIn(_ body: String) throws {
        let script = root.appendingPathComponent("conda/envs/minimap2/bin/minimap2")
        try """
        #!/bin/sh
        if [ "$1" = "--version" ]; then echo 2.28-r1209; exit 0; fi
        echo ran > "\(root.appendingPathComponent("minimap2-ran").path)"
        \(body)

        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    /// A SAM text with one line per read, each `(flag, 1-based position, CIGAR)`.
    private func writeSAM(_ lines: [(Int, Int, String)]) throws -> URL {
        var text = "@HD\tVN:1.6\n@SQ\tSN:MN908947.3\tLN:1000\n"
        for (unit, line) in lines.enumerated() {
            text += "\(unit)\t\(line.0)\t\(line.0 & 4 != 0 ? "*" : "MN908947.3")\t\(line.1)\t60\t\(line.2)\t*\t0\t0\t*\t*\n"
        }
        let url = root.appendingPathComponent("standin.sam")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private var environment: [String: String] {
        CLISIGTERMHarness.childEnvironment(overriding: [
            "LUNGFISH_CONDA_ROOT": root.appendingPathComponent("conda").path,
            "LUNGFISH_STORAGE_ROOT": root.appendingPathComponent("storage").path,
            "LUNGFISH_CONDA_SHARED_PKGS": "0",
        ])
    }

    private func arguments(primerBED: Bool = true, input: [String]? = nil, floor: String = "none") -> [String] {
        var arguments = ["fastq", "amplicon-downsample"] + (input ?? [work("reads.fastq").path])
        arguments += ["--output", child.path, "--cap", "2", "--platform", "ont", "--floor", floor, "--threads", "1",
                      "--format", "json"]
        if primerBED { arguments += ["--primer-bed", work("primers.bed").path, "--reference", work("reference.fasta").path] }
        return arguments
    }

    private struct Outcome {
        let status: Int32?
        let events: [[String: Any]]
        let stderr: String

        func named(_ event: String) -> [[String: Any]] { events.filter { $0["event"] as? String == event } }
        var last: [String: Any] { events.last ?? [:] }
    }

    private static func events(_ stdout: String) -> [[String: Any]] {
        stdout.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    private func runToEnd(_ arguments: [String]) async throws -> Outcome {
        let binary = try XCTUnwrap(CLISIGTERMHarness.cliBinaryURL(for: Self.self), "Build lungfish-cli beside the test bundle")
        let run = try ToolProcess.start(ToolProcessSpec(
            executableURL: binary, arguments: arguments, environment: environment, timeout: .seconds(30)
        ))
        let result = try await run.result()
        var status: Int32?
        if case .exited(let code) = result.termination { status = code }
        return Outcome(status: status, events: Self.events(result.stdoutText), stderr: result.stderrText)
    }

    private func scratchFolders() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("work").path)
            .filter { $0.hasPrefix(".amplicon-downsample-") }
    }

    func testExit0EndsInCompleteWithTheCompletionWords() async throws {
        let sam = try writeSAM([(0, 1, "424M"), (0, 1, "424M"), (16, 1, "424M"), (0, 351, "424M")])
        try standIn("cat '\(sam.path)'")
        let outcome = try await runToEnd(arguments())
        XCTAssertEqual(outcome.status, 0, outcome.stderr)
        XCTAssertEqual(outcome.events.first?["event"] as? String, "start")
        XCTAssertEqual(outcome.last["event"] as? String, "complete")
        XCTAssertEqual(outcome.last["message"] as? String,
                       "Kept 3 of 4 reads in 2 amplicons. 1 amplicon had fewer than 2 and kept every read.")
        XCTAssertEqual(outcome.named("complete").count, 1)
        XCTAssertTrue(outcome.named("log").allSatisfy { $0["level"] as? String != "warning" }, "\(outcome.events)")
        let members = Set(outcome.named("output").compactMap { ($0["path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } })
        XCTAssertEqual(members, ["reads.fastq", "amplicons.tsv", "kept-ids.txt"])
        XCTAssertEqual(try String(contentsOf: child.appendingPathComponent("kept-ids.txt"), encoding: .utf8).split(separator: "\n").count, 3)
        XCTAssertEqual(try scratchFolders(), [])
    }

    func testExit0WithAWarningWhenNoGroupForms() async throws {
        let sam = try writeSAM([(4, 0, "*"), (4, 0, "*"), (4, 0, "*"), (4, 0, "*")])
        try standIn("cat '\(sam.path)'")
        let outcome = try await runToEnd(arguments())
        XCTAssertEqual(outcome.status, 0, outcome.stderr)
        let warnings = outcome.named("log").filter { $0["level"] as? String == "warning" }
        XCTAssertEqual(warnings.compactMap { $0["message"] as? String },
                       ["No reads matched an amplicon of the primer scheme. Check that the scheme and its reference fit these reads."])
        XCTAssertEqual(outcome.last["event"] as? String, "complete")
        XCTAssertEqual(outcome.last["message"] as? String, "Kept 2 of 4 reads in 0 amplicons.")
    }

    func testExit65EndsInFailedNamingTheRecordBeforeAnyToolRuns() async throws {
        try standIn("exit 0")
        let set8 = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/amplicon-downsampling/set8_degenerate/mismatched_tail")
        let input = [set8.appendingPathComponent("R1.fastq").path, "--r2", set8.appendingPathComponent("R2.fastq").path]
        let outcome = try await runToEnd(arguments(primerBED: true, input: input))
        XCTAssertEqual(outcome.status, 65, outcome.stderr)
        XCTAssertEqual(outcome.last["event"] as? String, "failed")
        let words = try XCTUnwrap(outcome.last["error"] as? String)
        XCTAssertTrue(words.contains("record"), words)
        XCTAssertFalse(FileManager.default.fileExists(atPath: child.path), "a refused run writes no child")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("minimap2-ran").path))
        XCTAssertEqual(try scratchFolders(), [])
    }

    /// SF3 of reviews/L2.md: the record names `--primer-bed` and `--reference` with their SHA-256.
    func testTheRecordHoldsTheBEDAndReferenceChecksums() async throws {
        let sam = try writeSAM([(0, 1, "424M"), (0, 1, "424M"), (16, 1, "424M"), (0, 351, "424M")])
        try standIn("cat '\(sam.path)'")
        let outcome = try await runToEnd(arguments())
        XCTAssertEqual(outcome.status, 0, outcome.stderr)
        let record = try String(contentsOf: child.appendingPathComponent(".lungfish-provenance.json"), encoding: .utf8)
        for name in ["primers.bed", "reference.fasta"] {
            let digest = SHA256.hash(data: try Data(contentsOf: work(name))).map { String(format: "%02x", $0) }.joined()
            XCTAssertTrue(record.contains(digest), "the record holds the SHA-256 of \(name)")
            XCTAssertTrue(record.contains(name), "the record names \(name)")
        }
    }

    /// F9: `--primer-scheme` takes a `.lungfishprimers` folder and uses the `reference.fasta` it holds, so no
    /// `--reference` is given, and the record names the scheme with the checksums of its BED and reference.
    func testAPrimerSchemeBundleRunsWithTheReferenceItHolds() async throws {
        let sam = try writeSAM([(0, 1, "424M"), (0, 1, "424M"), (16, 1, "424M"), (0, 351, "424M")])
        try standIn("cat '\(sam.path)'")
        let bundle = try writeLabBundle()

        let outcome = try await runToEnd(arguments(primerBED: false) + ["--primer-scheme", bundle.path])
        XCTAssertEqual(outcome.status, 0, outcome.stderr)
        XCTAssertEqual(outcome.last["message"] as? String,
                       "Kept 3 of 4 reads in 2 amplicons. 1 amplicon had fewer than 2 and kept every read.")
        let record = try String(contentsOf: child.appendingPathComponent(".lungfish-provenance.json"), encoding: .utf8)
        XCTAssertTrue(record.contains("primerScheme") && record.contains("Lab-V1"), "the record names the scheme")
        let digest = SHA256.hash(data: try Data(contentsOf: work("reference.fasta"))).map { String(format: "%02x", $0) }.joined()
        XCTAssertTrue(record.contains(digest), "the record holds the bundled reference's SHA-256")
    }

    /// F10 brief item 9: the built CLI, run from the build folder and outside any app, finds the built-in ARTIC
    /// SARS-CoV-2 V5.3.2 scheme by name and uses the reference it holds, so no `--reference` is given.
    func testABuiltInSchemeRunsFromTheBuiltCLIOutsideTheApp() async throws {
        // Amplicon SARS-CoV-2_400_1 spans 47 to 447 on MN908947.3, so a 400-base read at 1-based 48 fills it.
        let sam = try writeSAM([(0, 48, "400M"), (0, 48, "400M"), (16, 48, "400M"), (0, 48, "400M")])
        try standIn("cat '\(sam.path)'")
        let binary = try XCTUnwrap(CLISIGTERMHarness.cliBinaryURL(for: Self.self))
        XCTAssertFalse(binary.path.contains(".app/"), "the CLI under test sits in no app")

        let outcome = try await runToEnd(arguments(primerBED: false) + ["--primer-scheme", "ARTIC-SARS-CoV-2-V5.3.2"])
        XCTAssertEqual(outcome.status, 0, "\(outcome.last) \(outcome.stderr)")
        XCTAssertEqual(outcome.last["event"] as? String, "complete")
        let record = try String(contentsOf: child.appendingPathComponent(".lungfish-provenance.json"), encoding: .utf8)
        XCTAssertTrue(record.contains("ARTIC-SARS-CoV-2-V5.3.2"), "the record names the scheme")
        XCTAssertTrue(record.contains("ARTIC-SARS-CoV-2-V5.3.2.lungfishprimers/reference.fasta"),
                      "the record names the bundled reference")
    }

    /// F10 brief item 8: a custom 8-column BED in the catalogue's form (two name prefixes for one amplicon, a PROBE row,
    /// column 8) is imported with its reference through `primers import`, and `--primer-scheme` runs it by its folder
    /// with no `--reference`, both through the built CLI.
    func testAnImportedCustomEightColumnBEDRunsEndToEnd() async throws {
        let bedText = [
            "# artic-bed-version v3.0",
            "MN908947.3\t0\t24\tlabA_1_LEFT_1\t1\t+\tACGTACGTACGTACGTACGTACGT\tpw=1.0",
            "MN908947.3\t200\t220\tlabA_1_PROBE_1\t1\t+\tACGTACGTACGTACGTACGT\t",
            "MN908947.3\t400\t424\tlabB_1_RIGHT_1\t1\t-\tACGTACGTACGTACGTACGTACGT\tpw=1.0",
            "MN908947.3\t350\t374\tlabA_2_LEFT_1\t2\t+\tACGTACGTACGTACGTACGTACGT\tpw=1.0",
            "MN908947.3\t750\t774\tlabA_2_RIGHT_1\t2\t-\tACGTACGTACGTACGTACGTACGT\tpw=1.0",
        ].joined(separator: "\n") + "\n"
        try bedText.write(to: work("lab8.bed"), atomically: true, encoding: .utf8)
        let bundle = work("Lab8.lungfishprimers")
        let binary = try XCTUnwrap(CLISIGTERMHarness.cliBinaryURL(for: Self.self))
        let imported = try await ToolProcess.start(ToolProcessSpec(
            executableURL: binary,
            arguments: ["primers", "import", "--bed", work("lab8.bed").path, "--reference", work("reference.fasta").path,
                        "--output", bundle.path],
            environment: environment, timeout: .seconds(30)
        )).result()
        guard case .exited(0) = imported.termination else {
            return XCTFail("primers import did not exit 0: \(imported.stdoutText) \(imported.stderrText)")
        }
        XCTAssertEqual(try Data(contentsOf: bundle.appendingPathComponent("reference.fasta")),
                       try Data(contentsOf: work("reference.fasta")), "the bundle keeps the reference as given")

        let sam = try writeSAM([(0, 1, "424M"), (0, 1, "424M"), (16, 1, "424M"), (0, 351, "424M")])
        try standIn("cat '\(sam.path)'")
        let outcome = try await runToEnd(arguments(primerBED: false) + ["--primer-scheme", bundle.path])
        XCTAssertEqual(outcome.status, 0, "\(outcome.last) \(outcome.stderr)")
        XCTAssertEqual(outcome.last["message"] as? String,
                       "Kept 3 of 4 reads in 2 amplicons. 1 amplicon had fewer than 2 and kept every read.")
        let record = try String(contentsOf: child.appendingPathComponent(".lungfish-provenance.json"), encoding: .utf8)
        XCTAssertTrue(record.contains("Lab8.lungfishprimers/reference.fasta"), "the bundled reference ran")
    }

    /// A custom scheme is first-class, so a malformed BED in it is refused (exit 65) before minimap2 runs, with words
    /// that name the bundle's file and the line. Every bundle's BED is `primers.bed`, so the bundle is named too.
    func testExit65AMalformedBEDInACustomSchemeNamesTheBundlesFileAndTheLine() async throws {
        try standIn("exit 0")
        let bundle = try writeLabBundle()
        let bed = try String(contentsOf: bundle.appendingPathComponent("primers.bed"), encoding: .utf8)
        var lines = bed.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        lines[1] = lines[1].split(separator: "\t").prefix(3).joined(separator: "\t")
        try lines.joined(separator: "\n").write(to: bundle.appendingPathComponent("primers.bed"), atomically: true, encoding: .utf8)

        let outcome = try await runToEnd(arguments(primerBED: false) + ["--primer-scheme", bundle.path])
        XCTAssertEqual(outcome.status, 65, outcome.stderr)
        XCTAssertEqual(outcome.last["error"] as? String,
                       "Line 2 of Lab-V1.lungfishprimers/primers.bed has 3 columns. A primer BED line has 4 to 8.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("minimap2-ran").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: child.path), "a refused run writes no child")
    }

    /// A custom scheme bundle, Lab-V1, holding this test's BED and reference.
    private func writeLabBundle() throws -> URL {
        let bundle = work("Lab-V1.lungfishprimers")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: work("primers.bed"), to: bundle.appendingPathComponent("primers.bed"))
        try FileManager.default.copyItem(at: work("reference.fasta"), to: bundle.appendingPathComponent("reference.fasta"))
        try "# Lab scheme\n".write(to: bundle.appendingPathComponent("PROVENANCE.md"), atomically: true, encoding: .utf8)
        try """
        {"schema_version": 1, "name": "Lab-V1", "display_name": "Lab V1",
         "reference_accessions": [{"accession": "MN908947.3", "canonical": true}], "primer_count": 4, "amplicon_count": 2}
        """.write(to: bundle.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        return bundle
    }

    /// SF3 of reviews/L2.md: a BED contig the reference lacks exits 65 naming it, before minimap2 runs.
    func testExit65ABEDContigMissingFromTheReference() async throws {
        try standIn("exit 0")
        let bed = try String(contentsOf: work("primers.bed"), encoding: .utf8)
        try bed.replacingOccurrences(of: "MN908947.3", with: "OTHER.1").write(to: work("primers.bed"), atomically: true, encoding: .utf8)
        let outcome = try await runToEnd(arguments())
        XCTAssertEqual(outcome.status, 65, outcome.stderr)
        XCTAssertEqual(outcome.last["event"] as? String, "failed")
        let words = try XCTUnwrap(outcome.last["error"] as? String)
        XCTAssertTrue(words.contains("OTHER.1"), words)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("minimap2-ran").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: child.path), "a refused run writes no child")
        XCTAssertEqual(try scratchFolders(), [])
    }

    /// Placeholder quality: every base of these reads carries one score, so `--floor quality` is not applied and the
    /// CLI says so in one line.
    func testConstantScoresSkipTheFloorWithOneLine() async throws {
        let sam = try writeSAM([(0, 1, "424M"), (0, 1, "424M"), (16, 1, "424M"), (0, 351, "424M")])
        try standIn("cat '\(sam.path)'")
        let outcome = try await runToEnd(arguments(floor: "quality"))
        XCTAssertEqual(outcome.status, 0, outcome.stderr)
        let line = "These reads carry placeholder quality scores, one value on every base as SRA Lite writes them, "
            + "so the quality floor was not applied."
        let logs = outcome.named("log").compactMap { $0["message"] as? String }
        XCTAssertEqual(logs.filter { $0 == line }.count, 1, "\(logs)")
    }

    func testExit1EndsInFailedAndTheChildHoldsOnlyTheFailureRecord() async throws {
        try standIn("echo 'stand-in minimap2 failed' >&2\nexit 1")
        let outcome = try await runToEnd(arguments())
        XCTAssertEqual(outcome.status, 1, outcome.stderr)
        XCTAssertEqual(outcome.last["event"] as? String, "failed")
        let words = try XCTUnwrap(outcome.last["error"] as? String)
        XCTAssertTrue(words.contains("minimap2 exited with status 1"), words)
        // ProvenanceWriter writes the record as .lungfish-provenance.json and its provenance/ folder.
        let left = try FileManager.default.contentsOfDirectory(atPath: child.path).sorted()
        XCTAssertEqual(left, [".lungfish-provenance.json", "provenance"], "the failure record and nothing else")
        XCTAssertEqual(try scratchFolders(), [])
    }

    func testSIGTERMExits125WithTheChildAndScratchGone() async throws {
        let pidFile = root.appendingPathComponent("minimap2.pid")
        try standIn("echo $$ > '\(pidFile.path)'\nexec /bin/sleep 300")
        let run = try CLISIGTERMHarness.launchCLI(arguments(), environment: [
            "LUNGFISH_CONDA_ROOT": root.appendingPathComponent("conda").path,
            "LUNGFISH_STORAGE_ROOT": root.appendingPathComponent("storage").path,
            "LUNGFISH_CONDA_SHARED_PKGS": "0",
        ], testClass: Self.self)
        defer { run.stop() }
        let toolPID = await CLISIGTERMHarness.waitForProcessID(in: pidFile)
        XCTAssertNotNil(toolPID, "the stand-in minimap2 never started")
        let stop = await CLISIGTERMHarness.cancel(run)
        CLISIGTERMHarness.assertCancelledExit(stop)
        CLISIGTERMHarness.assertNoProcessLeft(stop)
        let last = Self.events(stop.standardOutput).last ?? [:]
        XCTAssertEqual(last["event"] as? String, "failed", stop.standardOutput)
        XCTAssertEqual(last["error"] as? String, FastqAmpliconDownsampleSubcommand.cancelledMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: child.path), "the cancelled child is removed")
        XCTAssertEqual(try scratchFolders(), [], "the scratch folder is removed")
    }
}
