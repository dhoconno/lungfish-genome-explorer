// ImportFastqLoosePairExitTests.swift - the default import exits 3 when every failed sample was a loose pair out of step by name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero, lane W12-8, row IMPORT-LOOSE-PAIR-EXIT-64. ARCH's rule is that a refused input exits 3 and a failed
// sample exits 64. The plan route (`--write-plan`) and `fastq ingest` refuse two files out of step by name with exit 3
// before anything is written. The default import finds the same pair inside its first sample's own check, lists it
// under "Failed samples:" and exited 64, though no bundle was made. The design of the batch stays (review B-S2). A bad
// pair fails alone, the other samples go on, and an earlier bundle is kept. Only the run's exit code moves, to 3 when
// every failed sample failed on names out of step. A sample that failed for any other reason keeps 64.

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

    /// `<sample>_R1.fastq` and `<sample>_R2.fastq` in `folder` that hold no FASTQ record, so the sample fails on the
    /// files themselves and not on their names.
    private func writeNotFASTQPair(_ sample: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for mate in [1, 2] {
            try Data("this is not a FASTQ record\n".utf8).write(to: folder.appendingPathComponent("\(sample)_R\(mate).fastq"))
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

    private func bundles() -> [String] {
        let imports = project.appendingPathComponent("Imports", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: imports.path)) ?? []).sorted()
    }

    /// Red at the base, where the sample's own check refuses the pair and the run ends in the failed-sample code 64.
    func testAPairOutOfStepByNameIsARefusedInputAndExitsThree() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 3, 2])

        let status = try await importStatus(of: folder)

        XCTAssertEqual(status, 3)
        XCTAssertEqual(bundles(), [], "a refused pair makes no bundle")
    }

    /// The sample fails alone (review B-S2). A sample whose files are in step imports beside it, and only the run's
    /// code is a refusal's. Red at the base, where the code is 64.
    func testARefusedPairFailsAloneAndTheOtherSamplesGoOn() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 3, 2])
        try writePair("b", in: folder, r2Order: [1, 2, 3])

        let status = try await importStatus(of: folder)

        XCTAssertEqual(status, 3)
        XCTAssertEqual(bundles(), ["b.lungfishfastq"], "the sample in step is made and the refused one is not")
    }

    /// A failed sample of another kind keeps the failed-sample code, whatever else was refused beside it. Green at the
    /// base too, so the fix cannot take a real failure for a refusal.
    func testAFailedSampleOfAnotherKindKeepsTheFailedSampleCode() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 3, 2])
        try writeNotFASTQPair("c", in: folder)

        let status = try await importStatus(of: folder)

        XCTAssertEqual(status, 64)
        XCTAssertEqual(bundles(), [])
    }

    /// A pair in step is not touched, so the same fixture with R2 in R1's order imports and returns. Green at the base
    /// too.
    func testAPairInStepStillImports() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 2, 3])

        let status = try await importStatus(of: folder)

        XCTAssertNil(status)
        XCTAssertEqual(bundles(), ["a.lungfishfastq"])
    }

    // IMPORT-LOOSE-PAIR-COUNT-EXIT-64. A truncated R2 is a refused pair too. The sibling routes exit 3 for it
    // (`LooseMatePairCheck`), and the default import exited 64 at the base because only names out of step counted.

    /// R1 holds three reads and R2 two, which is `mateCountMismatch`. Red at the base, where the code is 64.
    func testATruncatedR2IsARefusedInputAndExitsThree() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 2])

        let status = try await importStatus(of: folder)

        XCTAssertEqual(status, 3)
        XCTAssertEqual(bundles(), [], "a refused pair makes no bundle")
    }

    /// One pair of each kind is two refused pairs, so the run exits 3. Red at the base, where one of the two failed
    /// samples counted and the code was 64.
    func testARunWithOnePairOfEachKindOfRefusalExitsThree() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 3, 2])
        try writePair("b", in: folder, r2Order: [1, 2])

        let status = try await importStatus(of: folder)

        XCTAssertEqual(status, 3)
        XCTAssertEqual(bundles(), [])
    }

    /// A truncated R2 beside a sample that failed for another reason keeps the failed-sample code. Green at the base
    /// too, so the fix cannot take a real failure for a refusal.
    func testATruncatedR2BesideAFailedSampleOfAnotherKindKeepsTheFailedSampleCode() async throws {
        let folder = root.appendingPathComponent("reads", isDirectory: true)
        try writePair("a", in: folder, r2Order: [1, 2])
        try writeNotFASTQPair("c", in: folder)

        let status = try await importStatus(of: folder)

        XCTAssertEqual(status, 64)
        XCTAssertEqual(bundles(), [])
    }
}
