// BuildDbTaxTriageNoReportCarryTests.swift - A rebuild of a TaxTriage folder that holds no report keeps the database's samples
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3-1, rows TAXTRIAGE-REBUILD-NO-REPORTS and TT-NO-REPORT-RESULT-STILL-FAILS (ruling BIO-c:46). Lane
// TT-m1 keeps the earlier database's rows of a sample that no report of the folder holds, named as not recounted. A folder
// in which no sample keeps a report, such as one sample whose rows came only from `top/` after an older build removed that
// folder, stopped before that carry with "No supported TaxTriage taxonomy report found", so the result could never be
// recounted and the viewer showed Build failed. The rebuild now carries every sample of the database already there and
// exits 0. With no database the refusal is today's. The runs use `taxtriage-mini` without `minimap2/` or `report/`, as
// `BuildDbTaxTriageKeepsTopTests` does, so no row names a BAM and no samtools runs.

import ArgumentParser
import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageNoReportCarryTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "build-db-taxtriage-no-report")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    // MARK: - Row 1, a folder with no report

    /// One sample whose rows came only from `top/`, built once, then left with no report as an older build's cleanup left it.
    /// The `--force` rebuild through the command exits 0, keeps every row and number the database held, names the sample in
    /// `not_recounted_samples` and records a build that completed. Red at the base, where the command threw.
    func testARebuildOfAFolderWithNoReportKeepsEverySampleOfItsDatabase() async throws {
        let result = root.appendingPathComponent("taxtriage", isDirectory: true)
        try makeTopOnlySample(at: result)
        _ = try await BuildDbCommand.TaxTriageSubcommand.buildDatabase(
            in: result, options: try options(force: false, noCleanup: true), events: .silent
        )
        let held = try rowSummary(in: result)
        XCTAssertFalse(held.isEmpty, "the first build reads SRR35517702 from top/")
        try FileManager.default.removeItem(at: result.appendingPathComponent("top", isDirectory: true))

        do {
            let command = try BuildDbCommand.TaxTriageSubcommand.parse([result.path, "--force"])
            try await command.run()
        } catch {
            return XCTFail("the rebuild of a folder with no report exits 0, but it threw: \(error)")
        }

        let databaseURL = result.appendingPathComponent("taxtriage.sqlite")
        let database = try TaxTriageDatabase(at: databaseURL)
        XCTAssertEqual(try rowSummary(in: result), held, "every row and number the database held")
        XCTAssertEqual(
            try database.fetchMetadata()[BuildDbCommand.TaxTriageSubcommand.notRecountedSamplesMetadataKey],
            "[\"SRR35517702\"]",
            "the database names the sample it did not recount"
        )
        XCTAssertFalse(database.isStale(forResultDirectory: result), "the app does not recount it again on every open")
        let sidecar = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: databaseURL)))
        XCTAssertFalse(sidecar.steps.contains { ($0.exitStatus ?? 0) != 0 }, "the rebuild completed")
    }

    /// The same folder with no database. Nothing can be carried, so the build stops with today's words and writes none.
    func testAFolderWithNoReportAndNoDatabaseIsRefusedAsBefore() async throws {
        let result = root.appendingPathComponent("taxtriage", isDirectory: true)
        try makeTopOnlySample(at: result)
        try FileManager.default.removeItem(at: result.appendingPathComponent("top", isDirectory: true))

        do {
            _ = try await BuildDbCommand.TaxTriageSubcommand.buildDatabase(
                in: result, options: try options(force: true), events: .silent
            )
            XCTFail("a folder with no report and no database is refused")
        } catch {
            XCTAssertEqual(
                (error as? ValidationError)?.message,
                "No supported TaxTriage taxonomy report found in \(result.path). Expected report/<sample>.odr.txt, "
                    + "<sample>.organisms.report.txt, report/multiqc_data/multiqc_confidences.txt, top/*.top_report.tsv, "
                    + "or serial sample subdirectories containing those reports",
                "\(error)"
            )
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: result.appendingPathComponent("taxtriage.sqlite").path),
            "a refused build writes no database"
        )
    }

    // MARK: - Row 4, the record names the carried database

    /// TT-REBUILD-RECORD-NO-CARRIED-INPUT. A batch of A, read from its report, and B, whose rows came only from `B/top/`,
    /// which an older build removed. The `--force` rebuild keeps B's rows from the earlier database, so its build step lists
    /// that database among its inputs with the digest it had before the rebuild replaced it. Red before the fix, whose
    /// inputs leave every database out.
    func testARebuildThatCarriesRowsNamesTheEarlierDatabaseAsAnInput() async throws {
        let batch = root.appendingPathComponent("taxtriage-batch", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: fixture("taxtriage-odr-3.3.8").appendingPathComponent("SRR12486983", isDirectory: true),
            to: batch.appendingPathComponent("A", isDirectory: true)
        )
        try makeTopOnlySample(at: batch.appendingPathComponent("B", isDirectory: true))
        _ = try await BuildDbCommand.TaxTriageSubcommand.buildDatabase(
            in: batch, options: try options(force: false, noCleanup: true), events: .silent
        )
        try FileManager.default.removeItem(at: batch.appendingPathComponent("B/top", isDirectory: true))
        let databaseURL = batch.appendingPathComponent("taxtriage.sqlite")
        let earlier = try XCTUnwrap(ProvenanceRecorder.sha256(of: databaseURL), "the first build wrote a database")

        _ = try await BuildDbCommand.TaxTriageSubcommand.buildDatabase(in: batch, options: try options(force: true), events: .silent)

        let database = try TaxTriageDatabase(at: databaseURL)
        XCTAssertEqual(try database.fetchMetadata()["not_recounted_samples"], "[\"SRR35517702\"]", "the rebuild carried B")
        XCTAssertNotEqual(ProvenanceRecorder.sha256(of: databaseURL), earlier, "the rebuild replaced the database")
        let sidecar = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: databaseURL)))
        let build = try XCTUnwrap(sidecar.steps.last, "the record holds the build step")
        XCTAssertTrue(
            build.inputs.contains {
                URL(fileURLWithPath: $0.path).lastPathComponent == "taxtriage.sqlite" && $0.checksumSHA256 == earlier && $0.role == .input
            },
            "the build step names the database it carried rows from: \(build.inputs.map(\.path))"
        )
    }

    // MARK: - Helpers

    private func fixture(_ name: String) -> URL {
        BuildDbStreamCapture.fixturesFolder.appendingPathComponent(name, isDirectory: true)
    }

    /// A sample folder of `taxtriage-mini` without its BAMs or its report, so its rows come only from
    /// `top/SRR35517702.top_report.tsv`.
    private func makeTopOnlySample(at destination: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.copyItem(at: fixture("taxtriage-mini"), to: destination)
        for folder in ["minimap2", "report"] {
            try fileManager.removeItem(at: destination.appendingPathComponent(folder, isDirectory: true))
        }
    }

    private func options(force: Bool, noCleanup: Bool = false) throws -> BuildDbRunOptions {
        BuildDbRunOptions(force: force, noCleanup: noCleanup, globalOptions: try GlobalOptions.parse([]))
    }

    /// Each row of `result`'s database with the numbers a person reads, in the order the database keeps them.
    private func rowSummary(in result: URL) throws -> [String] {
        let database = try TaxTriageDatabase(at: result.appendingPathComponent("taxtriage.sqlite"))
        return try database.fetchRows(samples: try database.fetchSamples().map(\.sample)).map { row in
            [
                row.sample, row.organism, row.taxId.map(String.init) ?? "nil", String(format: "%.4f", row.tassScore),
                String(row.readsAligned), row.uniqueReads.map(String.init) ?? "nil", row.primaryAccession ?? "nil",
                row.bamPath ?? "nil", row.accessionLength.map(String.init) ?? "nil",
            ].joined(separator: "|")
        }
    }
}
