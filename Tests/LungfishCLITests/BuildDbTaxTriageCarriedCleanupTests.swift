// BuildDbTaxTriageCarriedCleanupTests.swift - A rebuild of a serial batch keeps the fact that an older cleanup deleted top/
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// AFFECTED-SERIAL-CLEANUP-ROW-LOST-ON-REBUILD (lane X5-3, W10-2 review should-fix 3). A batch of the old serial runner shows
// TT-LEGACY-CLEANUP-REMOVES-TOP from the record beside its database (`AffectedResults+S1Sweep.swift:373-379`). Build-db
// writes over that record when it is an earlier build-db record (`BuildDbCommand+Provenance.swift:188-193`), and the app
// rebuilds a database of a build up to 14223 once, since its read-count mark is not current. So the row went at the first
// rebuild, though `top/` stays gone. Each case runs the command as the app's recount does, with `--no-cleanup`.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageCarriedCleanupTests: XCTestCase {
    private let cleanupRow = "TT-LEGACY-CLEANUP-REMOVES-TOP"
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "build-db-taxtriage-carried-cleanup")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testARebuildOfASerialBatchKeepsTheRowOfTheCleanupThatDeletedTop() async throws {
        let batch = try serialBatch(databaseRecord: "Lungfish 2026.10.29 (12045)", noCleanup: false)
        XCTAssertEqual(try shown(batch), [cleanupRow], "the older rebuild ran the cleanup")

        try await rebuild(batch)

        XCTAssertEqual(try shown(batch), [cleanupRow], "top/ is still gone after a rebuild that keeps it")
        try await rebuild(batch)
        XCTAssertEqual(try shown(batch), [cleanupRow], "and after the next")
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: sidecar(of: batch)))
        XCTAssertEqual(Array(try XCTUnwrap(record.steps.last).argv.dropFirst()),
                       ["build-db", "taxtriage", batch.path, "--force", "--no-cleanup"], "the last step is this rebuild")
    }

    func testARebuildOfASerialBatchWhoseOlderRebuildKeptTopShowsNoRow() async throws {
        let batch = try serialBatch(databaseRecord: "Lungfish 2026.10.29 (12045)", noCleanup: true)
        try await rebuild(batch)
        XCTAssertEqual(try shown(batch), [], "--no-cleanup kept top/")
    }

    /// A batch with one sample folder of `taxtriage-mini`, the root record of the serial runner, a database and, beside
    /// it, the record of a `build-db taxtriage <batch> --force` run of `appVersion`, with `--no-cleanup` when `noCleanup`.
    private func serialBatch(databaseRecord appVersion: String, noCleanup: Bool) throws -> URL {
        let batch = root.appendingPathComponent("taxtriage-batch", isDirectory: true)
        let sample = batch.appendingPathComponent("A", isDirectory: true)
        try FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: BuildDbStreamCapture.fixturesFolder.appendingPathComponent("taxtriage-mini", isDirectory: true), to: sample
        )
        try FileManager.default.removeItem(at: sample.appendingPathComponent("minimap2", isDirectory: true))
        var serial = ProvenanceEnvelope.fixture(workflowName: "TaxTriage Serial Batch")
        serial.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.10.21 (10132)")
        try ProvenanceJSON.encoder.encode(serial)
            .write(to: batch.appendingPathComponent(ProvenanceRecorder.provenanceFilename))
        let argv = ["lungfish-cli", "build-db", "taxtriage", batch.path, "--force"] + (noCleanup ? ["--no-cleanup"] : [])
        var older = ProvenanceEnvelope.fixture(workflowName: "lungfish build-db taxtriage", argv: argv)
        older.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        try ProvenanceJSON.encoder.encode(older).write(to: sidecar(of: batch))
        return batch
    }

    private func sidecar(of batch: URL) -> URL {
        ProvenanceRecorder.fileSidecarURL(for: batch.appendingPathComponent("taxtriage.sqlite"))
    }

    /// The app's recount of a stale database (`MainSplitViewController+ClassifierDisplay.swift:492`).
    private func rebuild(_ batch: URL) async throws {
        let command = try BuildDbCommand.TaxTriageSubcommand.parse([batch.path, "--force", "--no-cleanup"])
        try await command.run()
    }

    /// The ids of the legacy cleanup rows the batch shows, as the Inspector reads them with the files beside the record.
    private func shown(_ batch: URL) throws -> [String] {
        let record = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(from: batch))
        return AffectedResults.rows(for: record, kind: .taxTriage, recordFolder: batch).map(\.backlogID)
            .filter { $0 == cleanupRow }
    }
}
