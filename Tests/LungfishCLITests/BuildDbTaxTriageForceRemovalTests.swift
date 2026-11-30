// BuildDbTaxTriageForceRemovalTests.swift - A forced rebuild of a plain result names the database it replaced
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X2-2, row BUILDDB-FORCE-NO-REMOVAL-STEP. A rebuild of an executor result adds a removal step
// that names the database it replaced, with the digest the earlier record held (`rebuildExecutorResult`), so every file a
// record names either exists with its digest or has a step that says why it is gone. The plain `build-db taxtriage
// --force` wrote no such step, so an earlier database showed in the record only as a carried input, and a rebuild that
// carried nothing left no word of the file it replaced.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageForceRemovalTests: XCTestCase {
    private typealias Subcommand = BuildDbCommand.TaxTriageSubcommand

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "BuildDbTaxTriageForceRemoval")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    private func removalSteps(of record: ProvenanceEnvelope) -> [ProvenanceStep] {
        record.steps.filter { $0.resolvedOptions["operation"] == .string(RecordedRemovalStep.operation) }
    }

    /// Red at the base, where the record of the forced rebuild held no removal step. The first build replaces nothing, so
    /// its record holds none, as at the base.
    func testForcedRebuildRecordsTheRemovalOfTheDatabaseItReplaced() async throws {
        let batch = try makeBatch()
        let databaseURL = batch.appendingPathComponent("taxtriage.sqlite")
        let globalOptions = try GlobalOptions.parse([])

        let first = try await Subcommand.buildDatabase(in: batch, options: BuildDbRunOptions(globalOptions: globalOptions), events: .silent)
        XCTAssertTrue(removalSteps(of: try XCTUnwrap(first.result.record)).isEmpty, "the first build replaces no database")
        let earlierDigest = try XCTUnwrap(ProvenanceRecorder.sha256(of: databaseURL))
        let earlierSize = try ProvenanceFileHasher.fileSize(of: databaseURL)

        var again = BuildDbRunOptions(globalOptions: globalOptions)
        again.force = true
        let second = try await Subcommand.buildDatabase(in: batch, options: again, events: .silent)

        let record = try XCTUnwrap(second.result.record)
        let removal = try XCTUnwrap(removalSteps(of: record).first, "the record of a forced rebuild names the database it replaced")
        XCTAssertEqual(removal.toolName, Subcommand.replacedIndexRemovalToolName, "the executor rebuild's step, by name")
        let named = try XCTUnwrap(removal.inputs.first { URL(fileURLWithPath: $0.path).lastPathComponent == "taxtriage.sqlite" })
        XCTAssertEqual(named.checksumSHA256, earlierDigest, "the digest of the bytes that went")
        XCTAssertEqual(named.fileSize, earlierSize)
        XCTAssertEqual(record.steps.last?.toolName, "lungfish build-db taxtriage", "the run's own step stays last")
        XCTAssertNotEqual(try XCTUnwrap(ProvenanceRecorder.sha256(of: databaseURL)), earlierDigest, "the database is a new one")
    }

    /// A batch of one sample folder with an organism report that holds a row.
    private func makeBatch() throws -> URL {
        let batch = root.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let sample = BuildDbStreamCapture.fixturesFolder.appendingPathComponent("taxtriage-odr-3.3.8/SRR12486983", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: sample, to: batch.appendingPathComponent("SRR12486983", isDirectory: true))
        return batch
    }
}
