// ViralReconSingleEndAdapterRevisionRunTests.swift - Another Viral Recon revision gets no single-end adapter config
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// VIRALRECON-SE-ADAPTER-CONFIG-ANY-VERSION (ruling BIO-c, item L8). The single-end config holds the FASTP words of
// viralrecon 3.0.0, so in another revision it would replace that revision's own trim words. A run of another revision
// writes none, and prints and records one line saying that revision trims with its own FASTP words and fastp picks the
// adapter. A run at the pinned revision is the one `ViralReconSingleEndAdapterRunTests` covers.

import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ViralReconSingleEndAdapterRevisionRunTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-se-revision-run-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// The one line a run of `version` prints and records when it has a single-end sample.
    private func line(_ version: String) -> String {
        "Viral Recon \(version) trims its single-end samples with its own fastp settings, and fastp picks the adapter from the reads."
    }

    /// Runs `operation` with standard error read into a string, as the other CLI tests do.
    private func captureStandardError(_ operation: () async throws -> Void) async throws -> String {
        let pipe = Pipe()
        let original = dup(STDERR_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        var failure: Error?
        do { try await operation() } catch { failure = error }
        dup2(original, STDERR_FILENO)
        close(original)
        try? pipe.fileHandleForWriting.close()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        if let failure { throw failure }
        return String(decoding: data, as: UTF8.self)
    }

    /// One Illumina amplicon sample of single reads at `version`, or at the pinned revision when `version` is nil.
    private func runSingleEnd(
        version: String?, using runner: ViralReconSingleEndAdapterRunTests.ConfigKeepingRunner
    ) async throws -> (bundle: URL, stderr: String) {
        let plain = root.appendingPathComponent("reads/S1.fastq")
        try FileManager.default.createDirectory(at: plain.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "@a\nACGT\n+\nIIII\n@b\nACGT\n+\nIIII\n".write(to: plain, atomically: true, encoding: .utf8)
        // gzip, since viralrecon runs only a row of .fastq.gz files (VIRALRECON-PLAIN-FASTQ-NO-SPLIT-LATE-REFUSAL).
        let reads = plain.appendingPathExtension("gz")
        try await SystemToolProbe.gzip(plain, to: reads)
        let primerBED = root.appendingPathComponent("primers/primers.bed")
        try FileManager.default.createDirectory(at: primerBED.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "MN908947.3\t30\t54\tnCoV-2019_1_LEFT\t1\t+\n".write(to: primerBED, atomically: true, encoding: .utf8)
        let samplesheet = root.appendingPathComponent("samplesheet.csv")
        try "sample,fastq_1,fastq_2\nS1,\(reads.path),\n".write(to: samplesheet, atomically: true, encoding: .utf8)
        let bundle = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        var arguments = [
            "nf-core/viralrecon", "--executor", "docker", "--input", samplesheet.path,
            "--results-dir", root.appendingPathComponent("results").path,
            "--expected-output", root.appendingPathComponent("results").path, "--bundle-path", bundle.path,
            "--param", "platform=illumina", "--param", "protocol=amplicon", "--param", "genome=MN908947.3",
            "--param", "primer_bed=\(primerBED.path)", "--param", "max_cpus=2", "--param", "max_memory=4.GB", "--quiet",
        ]
        if let version { arguments += ["--version", version] }
        let stderr = try await captureStandardError {
            try await RunSubcommand.parse(arguments).run(nfCoreRunner: runner)
        }
        return (bundle, stderr)
    }

    private func configNames(of launch: NFCoreWorkflowLaunch) -> [String] {
        launch.arguments.indices.filter { launch.arguments[$0] == "-c" }.map {
            URL(fileURLWithPath: launch.arguments[$0 + 1]).lastPathComponent
        }
    }

    func testAnotherRevisionWritesNoAdapterConfigAndSaysSoOnStandardErrorAndInTheRecord() async throws {
        let runner = ViralReconSingleEndAdapterRunTests.ConfigKeepingRunner()
        let run = try await runSingleEnd(version: "2.6.0", using: runner)
        let launch = try XCTUnwrap(runner.launches.first, "the run launched nothing")
        XCTAssertFalse(
            configNames(of: launch).contains("lungfish-fastp-adapters.config"),
            "revision 2.6.0 got the FASTP words of 3.0.0 in \(configNames(of: launch))")
        XCTAssertNil(runner.configs["lungfish-fastp-adapters.config"])
        XCTAssertEqual(
            run.stderr.components(separatedBy: line("2.6.0")).count - 1, 1,
            "the line is on standard error once\n\(run.stderr)")
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: run.bundle))
        XCTAssertEqual(
            try envelope.legacyWorkflowRun().parameters["singleReadAdapters"],
            ParameterValue.string(line("2.6.0")),
            "the record holds the same line")
    }

    func testTheRunOfTheLockedRevisionStillWritesTheConfigAndPrintsNoLine() async throws {
        let runner = ViralReconSingleEndAdapterRunTests.ConfigKeepingRunner()
        let run = try await runSingleEnd(version: nil, using: runner)
        XCTAssertNotNil(runner.configs["lungfish-fastp-adapters.config"], "the pinned revision gets the config as before")
        XCTAssertFalse(run.stderr.contains("trims its single-end samples with its own fastp settings"), run.stderr)
        let envelope = try XCTUnwrap(ProvenanceEnvelopeReader.loadCanonical(from: run.bundle))
        let recorded = try XCTUnwrap(try envelope.legacyWorkflowRun().parameters["singleReadAdapters"])
        guard case .dictionary = recorded else {
            return XCTFail("the record names the adapters, not a line: \(recorded)")
        }
    }
}
