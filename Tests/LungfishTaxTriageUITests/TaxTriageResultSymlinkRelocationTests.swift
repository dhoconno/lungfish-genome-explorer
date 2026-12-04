// TaxTriageResultSymlinkRelocationTests.swift - A moved TaxTriage result rebases paths spelled through a link's target
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row TAXTRIAGE-SYMLINK-MOVED-REPORT-PATHS (lane W3B-12). The sidecar keeps the output folder as the run was given it, which
// may pass through a link, while the report, Krona and log paths may be spelled through the link's target. After the result
// moved, `relocatedResult` compared standardized paths only, so the paths spelled through the target stayed at the old
// place. It now also tries the old root's symlink-resolved form as a prefix, as `ClassifierAlignmentEvidenceValidator`
// compares resolved paths.

import XCTest
@testable import LungfishTaxTriageUI
import LungfishWorkflow
import LungfishTestSupport

@MainActor
final class TaxTriageResultSymlinkRelocationTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "taxtriage-symlink-move")
    }

    override func tearDown() async throws {
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    /// The run was given `link/proj/run`, where `link` points at `real`, and spelled its report, Krona and log paths through
    /// the target, as a tool that resolves its paths does. The result then moved to `moved/run`.
    private struct MovedRun {
        let stored: TaxTriageResult
        let link: URL
        let moved: URL
        let throughTarget: (report: URL, krona: URL, log: URL)
        let throughLink: URL
    }

    private func makeMovedRun() throws -> MovedRun {
        let fileManager = FileManager.default
        let real = root.appendingPathComponent("real", isDirectory: true)
        let run = real.appendingPathComponent("proj/run", isDirectory: true)
        try fileManager.createDirectory(at: run, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("link", isDirectory: true)
        try fileManager.createSymbolicLink(at: link, withDestinationURL: real)
        let given = link.appendingPathComponent("proj/run", isDirectory: true)
        let resolvedRun = run.resolvingSymlinksInPath()
        let report = resolvedRun.appendingPathComponent("reports/S1.organisms.report.txt")
        let krona = resolvedRun.appendingPathComponent("krona/S1.krona.html")
        let log = resolvedRun.appendingPathComponent("nextflow.log")
        let metrics = given.appendingPathComponent("metrics/S1.tass.tsv")
        XCTAssertNotEqual(report.path, given.appendingPathComponent("reports/S1.organisms.report.txt").path)

        let stored = TaxTriageResult(
            config: TaxTriageConfig(
                samples: [TaxTriageSample(sampleId: "S1", fastq1: root.appendingPathComponent("reads.fastq.gz"))],
                outputDirectory: given
            ),
            runtime: 1, exitCode: 0, outputDirectory: given,
            reportFiles: [report], metricsFiles: [metrics], kronaFiles: [krona], logFile: log,
            allOutputFiles: [report, metrics, krona, log]
        )
        let moved = root.appendingPathComponent("moved/run", isDirectory: true)
        try fileManager.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.moveItem(at: run, to: moved)
        return MovedRun(stored: stored, link: link, moved: moved, throughTarget: (report, krona, log), throughLink: metrics)
    }

    private func path(_ relative: String, under folder: URL) -> String {
        folder.standardizedFileURL.path + "/" + relative
    }

    /// The link still stands. Report, Krona and log paths spelled through its target move with the result, as do the
    /// paths spelled through the link. At the base the first three stayed at the old place.
    func testPathsSpelledThroughTheLinksTargetFollowTheMovedResult() throws {
        let run = try makeMovedRun()

        let relocated = TaxTriageResultViewController.relocatedResult(run.stored, to: run.moved)

        XCTAssertEqual(relocated.reportFiles.map(\.path), [path("reports/S1.organisms.report.txt", under: run.moved)])
        XCTAssertEqual(relocated.kronaFiles.map(\.path), [path("krona/S1.krona.html", under: run.moved)])
        XCTAssertEqual(relocated.logFile?.path, path("nextflow.log", under: run.moved))
        XCTAssertEqual(relocated.metricsFiles.map(\.path), [path("metrics/S1.tass.tsv", under: run.moved)])
        XCTAssertEqual(relocated.allOutputFiles.map(\.path), [
            path("reports/S1.organisms.report.txt", under: run.moved), path("metrics/S1.tass.tsv", under: run.moved),
            path("krona/S1.krona.html", under: run.moved), path("nextflow.log", under: run.moved),
        ])
        XCTAssertEqual(relocated.outputDirectory, run.moved)
    }

    /// The link is gone, so the old root no longer resolves and nothing names its target. The paths spelled through the old
    /// root still move with the result, and nothing fails.
    func testWithTheLinkGoneThePathsSpelledThroughTheOldRootStillMove() throws {
        let run = try makeMovedRun()
        try FileManager.default.removeItem(at: run.link)

        let relocated = TaxTriageResultViewController.relocatedResult(run.stored, to: run.moved)

        XCTAssertEqual(relocated.metricsFiles.map(\.path), [path("metrics/S1.tass.tsv", under: run.moved)])
        XCTAssertEqual(relocated.outputDirectory, run.moved)
        XCTAssertEqual(relocated.allOutputFiles.count, 4)
    }
}
