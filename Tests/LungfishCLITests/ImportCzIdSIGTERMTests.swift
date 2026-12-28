// ImportCzIdSIGTERMTests.swift - A SIGTERM to import cz-id, the command the CZ-ID row runs
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Phase 2.12 lane 12.06 (A63-M3, QA 1). The app's Cancel sends the command it runs SIGTERM. At the lane base
// `import cz-id` had no cancel, so the signal ended it before it wrote any record of the run (the pin of
// commit 22e540b79). The leaf now turns SIGTERM into a cancel. It exits 125 inside the grace, records the run
// as cancelled in the project, tells the row with a `failed` event and publishes no bundle.
//
// The command reads a large taxon report for seconds in a debug build, so a SIGTERM that follows the
// command's `Classifications` folder by a poll interval meets it at work. The two cases on a plain report meet
// that pre-read. The two on an export folder, which has no pre-read, meet the conversion while it writes the
// bundle (review 12.06-M1 fix 6). No tool and no network are needed.

import Darwin
import Foundation
import XCTest
import LungfishTestSupport

final class ImportCzIdSIGTERMTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "import-cz-id-sigterm")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testImportCzIdTurnsSIGTERMIntoACancelAndPublishesNothing() async throws {
        let held = try await startOnALargeReport(arguments: ["--format", "json"])
        defer { held.run.stop() }
        let stop = await CLISIGTERMHarness.assertSIGTERMCancels(
            held.run,
            record: { ImportCommandsSIGTERMTests.recordStatus(in: held.project) }
        )
        try ImportCommandsSIGTERMTests.assertCancelledEvents(stop.standardOutput)
        let parent = held.project.appendingPathComponent("Classifications", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: parent.path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".cz-id-") }, "private stage left after cancellation")
        XCTAssertEqual(
            ImportCommandsSIGTERMTests.bundles(in: held.project, folder: "Classifications"), [],
            "a cancelled import publishes no bundle"
        )
    }

    /// The same cancel with every core busy, which the grace must still cover.
    func testImportCzIdTurnsSIGTERMIntoACancelWithEveryCoreBusy() async throws {
        let held = try await startOnALargeReport(arguments: ["--format", "json"])
        defer { held.run.stop() }
        let burners = try CLISIGTERMHarness.launchBurners(count: ProcessInfo.processInfo.activeProcessorCount)
        defer { burners.forEach { $0.stop() } }
        let stop = await CLISIGTERMHarness.assertSIGTERMCancels(
            held.run,
            record: { ImportCommandsSIGTERMTests.recordStatus(in: held.project) }
        )
        try ImportCommandsSIGTERMTests.assertCancelledEvents(stop.standardOutput)
        let parent = held.project.appendingPathComponent("Classifications", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: parent.path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".cz-id-") }, "private stage left after cancellation")
        XCTAssertEqual(ImportCommandsSIGTERMTests.bundles(in: held.project, folder: "Classifications"), [])
    }

    /// Review 12.06-M1 fix 6. A cancel while the conversion writes the bundle, which the two cases above never meet,
    /// since they cancel during the pre-read of a plain report. The converter creates its private
    /// payload after parsing the export, before it writes any output files.
    func testImportCzIdCancelsDuringTheConversionOfAnExportFolderAndRemovesTheBundle() async throws {
        let held = try await startOnAnExportFolder()
        defer { held.run.stop() }
        let stop = await CLISIGTERMHarness.assertSIGTERMCancels(
            held.run,
            record: { ImportCommandsSIGTERMTests.recordStatus(in: held.project) }
        )
        try ImportCommandsSIGTERMTests.assertCancelledEvents(stop.standardOutput)
        let parent = held.project.appendingPathComponent("Classifications", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: parent.path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".cz-id-") }, "private stage left after cancellation")
        XCTAssertEqual(
            ImportCommandsSIGTERMTests.bundles(in: held.project, folder: "Classifications"), [],
            "the cancel removed the bundle the conversion was writing"
        )
    }

    /// The same cancel in the write phase with every core busy, which the grace must still cover.
    func testImportCzIdCancelsDuringTheConversionWithEveryCoreBusy() async throws {
        let held = try await startOnAnExportFolder()
        defer { held.run.stop() }
        let burners = try CLISIGTERMHarness.launchBurners(count: ProcessInfo.processInfo.activeProcessorCount)
        defer { burners.forEach { $0.stop() } }
        let stop = await CLISIGTERMHarness.assertSIGTERMCancels(
            held.run,
            record: { ImportCommandsSIGTERMTests.recordStatus(in: held.project) }
        )
        try ImportCommandsSIGTERMTests.assertCancelledEvents(stop.standardOutput)
        let parent = held.project.appendingPathComponent("Classifications", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(atPath: parent.path)
        XCTAssertFalse(names.contains { $0.hasPrefix(".cz-id-") }, "private stage left after cancellation")
        XCTAssertEqual(ImportCommandsSIGTERMTests.bundles(in: held.project, folder: "Classifications"), [])
    }

    // MARK: - Holding the command at work

    struct Held {
        let run: CLISIGTERMHarness.Run
        let project: URL
    }

    /// A taxon report with a root row and `rows` species rows, which a debug build reads for seconds.
    static func writeLargeReport(to url: URL, rows: Int = 200_000) throws {
        var text = "sample_name\tproject_id\tpipeline_version\tnt_db_version\tnr_db_version\ttax_id\ttaxon_name\trank"
            + "\tnt_read_count\tnt_rpm\tnr_read_count\tnr_rpm\n"
        text.reserveCapacity(rows * 110)
        text += "Held-Sample\tProject-42\t8.4\tnt_2025_12_01\tnr_2025_12_01\t1\troot\troot\t1200\t1000000\t1200\t1000000\n"
        for row in 0..<rows {
            text += "Held-Sample\tProject-42\t8.4\tnt_2025_12_01\tnr_2025_12_01\t\(100_000 + row)\tTaxon \(row)\tspecies"
                + "\t\(row % 97 + 1)\t\(row % 89 + 1)\t1\t1\n"
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Starts `import cz-id` on a large report and waits until the command has made the project's
    /// `Classifications` folder, which it does before it reads the report.
    func startOnALargeReport(arguments extra: [String] = []) async throws -> Held {
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let report = root.appendingPathComponent("taxon_report.tsv")
        try Self.writeLargeReport(to: report)
        let run = try CLISIGTERMHarness.launchCLI(
            ["import", "cz-id", report.path, "--project", project.path, "--sample-name", "Held Sample"] + extra,
            workingDirectory: root,
            testClass: Self.self
        )
        let reached = await CLISIGTERMHarness.waitForFile(project.appendingPathComponent("Classifications", isDirectory: true))
        if !reached {
            run.stop()
            XCTFail("the command never made the Classifications folder")
        }
        return Held(run: run, project: project)
    }

    /// Keep the same report size, 60-second discovery budget and poll interval. The private
    /// payload replaces the former visible bundle as the signal that both parses have finished.
    func startOnAnExportFolder() async throws -> Held {
        let project = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let export = root.appendingPathComponent("export", isDirectory: true)
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        try Self.writeLargeReport(to: export.appendingPathComponent("taxon_report.tsv"), rows: 100_000)
        let run = try CLISIGTERMHarness.launchCLI(
            ["import", "cz-id", export.path, "--project", project.path, "--sample-name", "Held Sample", "--format", "json"],
            workingDirectory: root,
            testClass: Self.self
        )
        let parent = project.appendingPathComponent("Classifications", isDirectory: true)
        let bundle = parent.appendingPathComponent("Held-Sample.lungfishtax", isDirectory: true)
        let reached = await waitUntil(timeout: .seconds(60), pollInterval: .milliseconds(20)) {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: parent.path) else { return false }
            let prefix = ".cz-id-"
            let stages = names.filter {
                $0.hasPrefix(prefix) && UUID(uuidString: String($0.dropFirst(prefix.count))) != nil
            }
            guard stages.count == 1, let stage = stages.first else { return false }
            let payload = parent.appendingPathComponent(stage).appendingPathComponent("payload", isDirectory: true)
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: payload.path, isDirectory: &directory) && directory.boolValue
        }
        if !reached {
            run.stop()
            XCTFail("the converter never made its private payload")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: bundle.path))
        return Held(run: run, project: project)
    }
}
