// ImportFastqLoosePairExitTests.swift - the default import refuses a loose pair out of step by name with exit 3
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero, lane W12-8, row IMPORT-LOOSE-PAIR-EXIT-64. ARCH's rule is that a refused input exits 3 and a failed
// sample exits 64. The plan route (`--write-plan`) and `fastq ingest` refuse two files out of step by name with exit 3
// before anything is written, but the default import found the same pair inside its first sample, listed it under
// "Failed samples:" and exited 64, though no bundle was made. The words stay the interleaver's.

import XCTest
import ArgumentParser
@testable import LungfishCLI
import LungfishTestSupport
import LungfishWorkflow

final class ImportFastqLoosePairExitTests: XCTestCase {

    private var root: URL!
    private var project: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "import-fastq-loose-pair-exit")
        project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// `<sample>_R1.fastq` and `<sample>_R2.fastq` in `folder`. Both files hold the reads p1, p2 and p3 with Illumina
    /// comments, R1 in that order and R2 in `r2Order`, so the counts are equal and only the names tell the files apart.
    private func writePair(_ sample: String, in folder: URL, r2Order: [Int]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (mate, order) in [(1, [1, 2, 3]), (2, r2Order)] {
            let text = order.map { "@\(sample)p\($0) \(mate):N:0:ACGT\nACGTACGT\n+\nIIIIIIII\n" }.joined()
            try Data(text.utf8).write(to: folder.appendingPathComponent("\(sample)_R\(mate).fastq"))
        }
    }

    /// The exit status `import fastq <folder>` ends with, or nil when it returns.
    private func importStatus(of folder: URL) async throws -> Int32? {
        let command = try ImportCommand.FastqSubcommand.parse([
            folder.path, "--project", project.path, "--platform", "illumina", "--quality-binning", "none",
            "--no-optimize-storage", "--no-color",
        ])
        do {
            try await command.run()
        } catch let error as ExitCode {
            return error.rawValue
        }
        return nil
    }

    private var imports: URL { project.appendingPathComponent("Imports", isDirectory: true) }

    private func bundles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: imports.path)) ?? []).sorted()
    }

    /// Red at the base, where the sample's own check refuses the pair and the run ends in the failed-sample code 64.
    func testAPairOutOfStepByNameIsARefusedInputAndExitsThree() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 3, 2])

        let status = try await importStatus(of: folder)

        XCTAssertEqual(status, 3)
        XCTAssertEqual(bundles(), [], "a refused pair makes no bundle")
    }

    /// The refusal comes before any sample starts, as the plan route's does, so a sample whose files are in step makes no
    /// bundle in the same run. Red at the base, where that sample imports and the run exits 64.
    func testARefusedPairStopsTheBatchBeforeAnySampleIsMade() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 3, 2])
        try writePair("b", in: folder, r2Order: [1, 2, 3])

        let status = try await importStatus(of: folder)

        XCTAssertEqual(status, 3)
        XCTAssertEqual(bundles(), [], "no sample of a refused batch is made")
    }

    /// A pair in step is not touched by the check, so the same fixture with R2 in R1's order imports and returns.
    func testAPairInStepStillImports() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 2, 3])

        let status = try await importStatus(of: folder)

        XCTAssertNil(status)
        XCTAssertEqual(bundles(), ["a.lungfishfastq"])
    }

    /// A sample whose bundle is complete is skipped by the import, so a rerun does not read its files again and a pair
    /// that went out of step since is not refused. The first run makes the bundle, then R2 is rewritten out of step.
    func testARerunDoesNotReadTheFilesOfASampleItSkips() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 2, 3])
        let first = try await importStatus(of: folder)
        XCTAssertNil(first)

        try writePair("a", in: folder, r2Order: [1, 3, 2])
        let rerun = try await importStatus(of: folder)

        XCTAssertNil(rerun, "the sample is skipped, so its files are not checked")
        XCTAssertEqual(bundles(), ["a.lungfishfastq"])
    }
}
