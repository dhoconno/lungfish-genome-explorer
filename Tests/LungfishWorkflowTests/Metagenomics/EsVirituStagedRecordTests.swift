// EsVirituStagedRecordTests.swift - What an EsViritu run with a space in a path records and leaves behind
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X10-6, rows ESV-RECORD-STAGED-PATHS and ESV-FAILED-RUN-TEMP-FOLDER-LEFT. EsViritu cannot read a path with
// a space, so `EsVirituPipeline.detect` links each input into `_input_links` and, for a spaced output folder, runs the tool in an
// `esviritu-` folder of the project's `.tmp`, which it moves the results out of and removes. The stand-in micromamba below
// stands in for EsViritu, writes an empty detection table into the output folder it is given and exits 0, or exits 1 while the
// fail flag exists. The output folder lies in a project whose name holds a space. No EsViritu runs.

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

private struct StagedRecordStandIn {
    let root: URL
    let project: URL
    let condaManager: CondaManager
    let database: URL
    let reads: URL
    /// While this file exists the stand-in EsViritu exits 1 before it writes anything, as a run that fails does.
    let failFlag: URL

    init() throws {
        let fm = FileManager.default
        root = try TestTempDirectory.make(prefix: "esviritu-staged-record")
        project = root.appendingPathComponent("My Project.lungfish", isDirectory: true)
        database = root.appendingPathComponent("esviritu-db", isDirectory: true)
        failFlag = root.appendingPathComponent("fail.flag")
        try fm.createDirectory(at: database, withIntermediateDirectories: true)
        let readsFolder = root.appendingPathComponent("Run A", isDirectory: true)
        try fm.createDirectory(at: readsFolder, withIntermediateDirectories: true)
        reads = readsFolder.appendingPathComponent("reads.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: reads, atomically: true, encoding: .utf8)
        let micromamba = root.appendingPathComponent("stand-in-micromamba")
        try Self.script
            .replacingOccurrences(of: "__FAIL__", with: failFlag.path)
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

    /// One unpaired run of the one input, into a folder of the project, so the input and the output both hold a space.
    var config: EsVirituConfig {
        EsVirituConfig(
            inputFiles: [reads], isPairedEnd: false, sampleName: "sample",
            outputDirectory: project.appendingPathComponent("Analyses/esviritu/sample", isDirectory: true),
            databasePath: database, threads: 2, readFormat: .unpaired
        )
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
        if [ -e '__FAIL__' ]; then echo "EsViritu stand-in failed on request" >&2; exit 1; fi
        sample=""; output=""
        while [ "$#" -gt 0 ]; do
          case "$1" in
            -s) shift; sample="$1" ;;
            -o) shift; output="$1" ;;
          esac
          shift
        done
        mkdir -p "$output"
        printf 'sample_ID\tName\tdescription\tLength\tSegment\tAccession\tAssembly\tAsm_length\tkingdom\tphylum\ttclass\torder\tfamily\tgenus\tspecies\tsubspecies\tRPKMF\tread_count\tcovered_bases\tmean_coverage\tavg_read_identity\tPi\tfiltered_reads_in_sample\n' > "$output/$sample.detected_virus.info.tsv"
        echo "EsViritu stand-in finished" >&2
        exit 0
        """#
}

final class EsVirituStagedRecordTests: XCTestCase {
    /// The word after `flag` in `argv`.
    private func value(after flag: String, in argv: [String]) -> String? {
        argv.firstIndex(of: flag).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil }
    }

    /// ESV-RECORD-STAGED-PATHS (S3). With a space in the input or the output path the tool is given a link in `_input_links`
    /// and a folder of the project's `.tmp`, and the run removes both. The step recorded those, so its command could not be
    /// replayed, while the inputs and outputs of the same step name the real files. The manager's ruling on the row keeps the
    /// command as run (`READ-PAIRING.md:140`), so the step's command still names the link and the folder the tool was given,
    /// and its `durableReplayArgv` names the real input file and output folder, which a person or a script replays.
    func testTheStepRecordsWhatRanAndItsReplayCommandNamesTheRealInputAndOutputPaths() async throws {
        let standIn = try StagedRecordStandIn()
        defer { standIn.remove() }
        let config = standIn.config

        _ = try await EsVirituPipeline(condaManager: standIn.condaManager).detect(config: config)

        let record = try XCTUnwrap(
            ProvenanceEnvelopeReader.loadCanonical(from: config.outputDirectory), "no record in \(config.outputDirectory.path)"
        )
        let step = try XCTUnwrap(record.steps.first { $0.toolName == "EsViritu" }, "no EsViritu step")
        XCTAssertTrue(value(after: "-r", in: step.argv)?.contains("/_input_links/") == true, "the command is not what ran: \(step.argv)")
        XCTAssertTrue(value(after: "-o", in: step.argv)?.contains("/.tmp/esviritu-") == true, "the command is not what ran: \(step.argv)")
        let replay = try XCTUnwrap(step.durableReplayArgv, "a run that staged paths records no replay command, for \(step.argv)")
        XCTAssertEqual(replay.first, "EsViritu", "\(replay)")
        XCTAssertEqual(value(after: "-r", in: replay), config.inputFiles[0].path, "the replay command read \(replay)")
        XCTAssertEqual(value(after: "-o", in: replay), config.outputDirectory.path, "the replay command wrote \(replay)")
        XCTAssertFalse(replay.contains { $0.contains("/_input_links/") || $0.contains("/.tmp/esviritu-") }, "the replay command names staging: \(replay)")
    }

    /// A run that staged nothing records its command as run and no replay command, so the record of a run with no space in
    /// a path, which the goldens and the replay exporter read, holds no new key.
    func testARunThatStagedNothingRecordsNoReplayCommand() async throws {
        let standIn = try StagedRecordStandIn()
        defer { standIn.remove() }
        let reads = standIn.root.appendingPathComponent("plain.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: reads, atomically: true, encoding: .utf8)
        let config = EsVirituConfig(
            inputFiles: [reads], isPairedEnd: false, sampleName: "sample",
            outputDirectory: standIn.root.appendingPathComponent("out/sample", isDirectory: true),
            databasePath: standIn.database, threads: 2, readFormat: .unpaired
        )

        _ = try await EsVirituPipeline(condaManager: standIn.condaManager).detect(config: config)

        let record = try XCTUnwrap(
            ProvenanceEnvelopeReader.loadCanonical(from: config.outputDirectory), "no record in \(config.outputDirectory.path)"
        )
        let step = try XCTUnwrap(record.steps.first { $0.toolName == "EsViritu" }, "no EsViritu step")
        XCTAssertNil(step.durableReplayArgv, "a run that staged nothing recorded a replay command: \(String(describing: step.durableReplayArgv))")
        XCTAssertEqual(value(after: "-r", in: step.argv), reads.path, "\(step.argv)")
    }

    /// Runs `detect` on the failing stand-in and returns once it has thrown the pipeline's error.
    private func failedRun(_ standIn: StagedRecordStandIn, _ config: EsVirituConfig) async throws {
        XCTAssertTrue(FileManager.default.createFile(atPath: standIn.failFlag.path, contents: Data()))
        do {
            _ = try await EsVirituPipeline(condaManager: standIn.condaManager).detect(config: config)
            XCTFail("the stand-in EsViritu was set to fail")
        } catch is EsVirituPipelineError {
            // The failed run.
        }
    }

    /// ESV-FAILED-RUN-TEMP-FOLDER-LEFT (S3). With a space in the output path the run works in an `esviritu-` folder of the
    /// project's `.tmp` and removes it once the results are copied back, so a run that failed left the folder behind.
    func testAFailedRunWithASpaceInTheOutputPathLeavesNoTempFolderInTheProject() async throws {
        let standIn = try StagedRecordStandIn()
        defer { standIn.remove() }

        try await failedRun(standIn, standIn.config)

        let temp = standIn.project.appendingPathComponent(".tmp", isDirectory: true)
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []).filter { $0.hasPrefix("esviritu-") }
        XCTAssertEqual(left, [], "a failed run left its output folder in \(temp.path)")
    }

    /// The cleanup removes the staged output folder only. With a space in an input path and none in the output path the run
    /// works in the output folder itself, so a failed run must leave that folder, which the person named, where it is.
    func testAFailedRunWithASpaceOnlyInAnInputPathKeepsItsOwnOutputFolder() async throws {
        let standIn = try StagedRecordStandIn()
        defer { standIn.remove() }
        let config = EsVirituConfig(
            inputFiles: [standIn.reads], isPairedEnd: false, sampleName: "sample",
            outputDirectory: standIn.root.appendingPathComponent("out/sample", isDirectory: true),
            databasePath: standIn.database, threads: 2, readFormat: .unpaired
        )

        try await failedRun(standIn, config)

        XCTAssertTrue(FileManager.default.fileExists(atPath: config.outputDirectory.path), "a failed run removed the output folder it was given")
    }
}
