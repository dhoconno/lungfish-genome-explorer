// BuildDbTaxTriageCarriedAccessionReadTests.swift - A rebuild stops when it cannot read a carried sample's accession entries
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X2-2, row TAXTRIAGE-CARRIED-ACCESSION-READ-SILENT. A rebuild keeps the earlier database's rows
// of each sample that no report of the folder holds (`BuildDbCommand+TaxTriageCarried.swift`). It reads those rows with
// `try`, so a database it cannot read stops the build and the earlier database stays. It read the accession entries of
// the same samples with `try?`, so an `accession_map` it could not read became an empty list, and the rebuild published a
// database whose carried sample had no references and said nothing. The batch is the one of
// `BuildDbTaxTriageRebuildKeepsSamplesTests`, where sample B has only a top report that an older build's cleanup removed.

import ArgumentParser
import XCTest
import SQLite3
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageCarriedAccessionReadTests: XCTestCase {
    private typealias Subcommand = BuildDbCommand.TaxTriageSubcommand

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "BuildDbTaxTriageCarriedAccessionRead")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// Red at the base, where the forced rebuild went on, carried B with no accession entries and printed no word.
    func testDamagedAccessionMapFailsTheRebuildWithWords() async throws {
        let batch = try makeBatch()
        let databaseURL = batch.appendingPathComponent("taxtriage.sqlite")
        let globalOptions = try GlobalOptions.parse([])
        _ = try await Subcommand.buildDatabase(in: batch, options: BuildDbRunOptions(globalOptions: globalOptions), events: .silent)
        let rowsOfB = try TaxTriageDatabase(at: databaseURL).fetchRows(samples: ["B"]).count
        XCTAssertGreaterThan(rowsOfB, 0, "the first build reads B from top/")
        try FileManager.default.removeItem(at: batch.appendingPathComponent("B/top", isDirectory: true))
        // A column renamed away keeps the table and its name, so the earlier database still opens and the query for a
        // carried sample's accession entries fails. A dropped table fails the open check, which carries nothing.
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(databaseURL.path, &handle), SQLITE_OK)
        XCTAssertEqual(
            sqlite3_exec(handle, "ALTER TABLE accession_map RENAME COLUMN accession TO accession_unreadable", nil, nil, nil),
            SQLITE_OK
        )
        sqlite3_close(handle)

        var again = BuildDbRunOptions(globalOptions: globalOptions)
        again.force = true
        var failure: Error?
        do {
            _ = try await Subcommand.buildDatabase(in: batch, options: again, events: .silent)
        } catch {
            failure = error
        }

        let error = try XCTUnwrap(
            failure, "the rebuild went on and published a database whose carried sample B has no accession entries"
        )
        // Since lane W3A-5 (TT-CARRY-QUERY-FAILED-WORDS) the carry throws a ValidationError whose message holds these words.
        let words = (error as? ValidationError)?.message ?? error.localizedDescription
        XCTAssertTrue(words.contains("TaxTriage database query failed"), "the words are the database's own, as the rows' are: \(words)")
        XCTAssertTrue(words.contains("accession"), "the words name the accession entries: \(words)")
        XCTAssertEqual(
            try TaxTriageDatabase(at: databaseURL).fetchRows(samples: ["B"]).count, rowsOfB, "the earlier database stays"
        )
    }

    /// A batch of sample A, with an organism report that holds a row, and sample B, whose organism report holds its
    /// header alone and whose only rows are in `top/B.top_report.tsv`.
    private func makeBatch() throws -> URL {
        let batch = root.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let sampleA = BuildDbStreamCapture.fixturesFolder
            .appendingPathComponent("taxtriage-odr-3.3.8/SRR12486983", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sampleA, to: batch.appendingPathComponent("SRR12486983", isDirectory: true))

        let report = try String(contentsOf: sampleA.appendingPathComponent("report/SRR12486983.odr.txt"), encoding: .utf8)
        let header = try XCTUnwrap(report.components(separatedBy: "\n").first, "the fixture report holds a header")
        let reportFolder = batch.appendingPathComponent("B/report", isDirectory: true)
        let topFolder = batch.appendingPathComponent("B/top", isDirectory: true)
        try FileManager.default.createDirectory(at: reportFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: topFolder, withIntermediateDirectories: true)
        try Data((header + "\n").utf8).write(to: reportFolder.appendingPathComponent("B.odr.txt"))
        let top = "abundance\tclade_fragments_covered\tnumber_fragments_assigned\trank\ttaxid\tname\n"
            + "0.5\t7.0\t7.0\tS\t3052040\tBocaparvovirus primate1\n"
        try Data(top.utf8).write(to: topFolder.appendingPathComponent("B.top_report.tsv"))
        return batch
    }
}
