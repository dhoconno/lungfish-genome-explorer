// EsVirituCopyBackTests.swift - An EsViritu result that cannot be moved out of the temp folder fails the run and is kept
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane ESV, row ESVIRITU-COPY-BACK-DROPS-OUTPUT (S2, S1 by BIO). With a space in the output path
// `EsVirituPipeline.detect` runs the tool in an `esviritu-` folder of the project's `.tmp` and then moves each result into the
// output folder. Each move was a `try?` and the folder was removed after, so a result whose move failed went with the folder
// while the run finished. The stand-in micromamba below stands in for EsViritu. It writes an empty detection table and a
// coverage table into the folder it is given and exits 0. A folder at the coverage table's name in the output folder, holding
// a folder that cannot be written, makes that table's move fail as a full disk or a permission would. No EsViritu runs.

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

final class EsVirituCopyBackTests: XCTestCase {
    private var root: URL!
    /// A folder the test made read-only, which teardown makes writable again so it can be removed.
    private var locked: URL?

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "esviritu-copy-back")
    }

    override func tearDownWithError() throws {
        if let locked {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
        }
        TestTempDirectory.cleanup(root)
    }

    /// The project folder, whose name holds a space, so the run works in an `esviritu-` folder of its `.tmp`.
    private var project: URL { root.appendingPathComponent("My Project.lungfish", isDirectory: true) }

    /// One unpaired run of one input into a folder of the project, with the stand-in as EsViritu.
    private func standInRun() throws -> (EsVirituPipeline, EsVirituConfig) {
        let fm = FileManager.default
        let database = root.appendingPathComponent("esviritu-db", isDirectory: true)
        try fm.createDirectory(at: database, withIntermediateDirectories: true)
        let reads = root.appendingPathComponent("reads.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: reads, atomically: true, encoding: .utf8)
        let micromamba = root.appendingPathComponent("stand-in-micromamba")
        try Self.script.write(to: micromamba, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: micromamba.path)
        let condaManager = CondaManager(
            rootPrefix: root.appendingPathComponent("conda", isDirectory: true),
            bundledMicromambaProvider: { micromamba },
            bundledMicromambaVersionProvider: { "2.0.0" }
        )
        let config = EsVirituConfig(
            inputFiles: [reads], isPairedEnd: false, sampleName: "sample",
            outputDirectory: project.appendingPathComponent("Analyses/esviritu/sample", isDirectory: true),
            databasePath: database, threads: 2, readFormat: .unpaired
        )
        return (EsVirituPipeline(condaManager: condaManager), config)
    }

    /// The `esviritu-` folders in the project's `.tmp`.
    private func tempFolders() -> [URL] {
        let temp = project.appendingPathComponent(".tmp", isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []
        return names.filter { $0.hasPrefix("esviritu-") }.map { temp.appendingPathComponent($0, isDirectory: true) }
    }

    /// ESVIRITU-COPY-BACK-DROPS-OUTPUT (S2). A result that cannot be moved into the output folder fails the run with words
    /// that name the file and where it is, and the temp folder stays, so the file is not lost.
    func testAResultThatCannotBeMovedIntoTheOutputFolderFailsTheRunAndIsKept() async throws {
        let fm = FileManager.default
        let (pipeline, config) = try standInRun()
        // The coverage table's name in the output folder is a folder that cannot be emptied, so the table cannot move there.
        let blocker = config.coverageURL.appendingPathComponent("locked", isDirectory: true)
        try fm.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("earlier".utf8).write(to: blocker.appendingPathComponent("file"))
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: blocker.path)
        locked = blocker
        let keptTables = { self.tempFolders().map { $0.appendingPathComponent("sample.virus_coverage_windows.tsv") }.filter { fm.fileExists(atPath: $0.path) } }

        do {
            _ = try await pipeline.detect(config: config)
            XCTFail("the run finished while sample.virus_coverage_windows.tsv could not be moved into \(config.outputDirectory.path), and the table kept in .tmp is \(keptTables().map(\.path))")
        } catch let error as EsVirituPipelineError {
            let words = error.localizedDescription
            XCTAssertTrue(words.contains("sample.virus_coverage_windows.tsv"), "the words do not name the file: \(words)")
            XCTAssertTrue(words.contains("/.tmp/esviritu-"), "the words do not say where the file is kept: \(words)")
        }

        let kept = keptTables()
        XCTAssertEqual(kept.count, 1, "the coverage table that could not be moved is gone; the project's .tmp holds \(tempFolders().map(\.lastPathComponent))")
        XCTAssertEqual(try kept.first.map { try String(contentsOf: $0, encoding: .utf8) }, "stand-in coverage\n")
    }

    /// A run whose results all move into the output folder leaves no `esviritu-` folder in the project.
    func testARunWhoseResultsAllMoveLeavesNoTempFolder() async throws {
        let (pipeline, config) = try standInRun()

        _ = try await pipeline.detect(config: config)

        XCTAssertTrue(FileManager.default.fileExists(atPath: config.detectionOutputURL.path), "the detection table did not move")
        XCTAssertTrue(FileManager.default.fileExists(atPath: config.coverageURL.path), "the coverage table did not move")
        XCTAssertEqual(tempFolders().map(\.lastPathComponent), [], "a run whose results all moved left its temp folder")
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
        echo "stand-in coverage" > "$output/$sample.virus_coverage_windows.tsv"
        exit 0
        """#
}
