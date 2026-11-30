// ProvenanceInspectorSerialBatchCleanupTests.swift - A batch of the old serial runner reads its database's build-db record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// TT-LEGACY-SERIAL-ROOT-NO-ROW (BIO-a). A TaxTriage batch of the serial runner keeps the root record `TaxTriage Serial
// Batch` (`BuildDbTaxTriageCleanupFreezeTests.swift:258-260`), and build-db leaves that record alone, so only the record
// beside the database names the rebuild. When that record ran the command's own cleanup with a build up to 14223, which
// deleted `top/`, the result shows TT-LEGACY-CLEANUP-REMOVES-TOP. The row is judged by the database record's build, since
// that rebuild is the one that deleted the folder. Each case drives `load(item:)` with both records on disk.

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishWorkflow

@MainActor
final class ProvenanceInspectorSerialBatchCleanupTests: XCTestCase {
    private let cleanupRow = "TT-LEGACY-CLEANUP-REMOVES-TOP"
    private let serialBatch = "TaxTriage Serial Batch"

    func testASerialBatchWhoseDatabaseRecordRanTheCleanupShowsTheLegacyCleanupRow() async throws {
        let batch = try serialBatchFolder(databaseRecord: "Lungfish 2026.10.29 (12045)", noCleanup: false)
        let loaded = try await loadTaxTriageResult(batch)
        XCTAssertTrue(loaded.posted.contains(cleanupRow), "\(loaded.posted)")
        XCTAssertTrue(loaded.warnings.contains(try affectedWords([cleanupRow])[0]), "the Warnings name it too")
    }

    func testASerialBatchWhoseDatabaseRecordSkippedTheCleanupShowsNoLegacyCleanupRow() async throws {
        let batch = try serialBatchFolder(databaseRecord: "Lungfish 2026.10.29 (12045)", noCleanup: true)
        let posted = try await loadTaxTriageResult(batch).posted
        XCTAssertFalse(posted.contains(cleanupRow), "--no-cleanup kept top/")
    }

    func testASerialBatchRebuiltByABuildThatKeepsTopShowsNoLegacyCleanupRow() async throws {
        let batch = try serialBatchFolder(databaseRecord: "Lungfish 2026.11.17 (14707)", noCleanup: false)
        let posted = try await loadTaxTriageResult(batch).posted
        XCTAssertFalse(posted.contains(cleanupRow), "the cleanup keeps top/ since TT-m1")
    }

    func testAnExecutorRootDoesNotReadTheDatabaseRecord() async throws {
        let batch = try serialBatchFolder(
            databaseRecord: "Lungfish 2026.10.29 (12045)", noCleanup: false, root: "lungfish.taxtriage.run"
        )
        let posted = try await loadTaxTriageResult(batch).posted
        XCTAssertFalse(posted.contains(cleanupRow), "an executor's cleanup kept top/")
    }

    /// A TaxTriage batch whose root record is `root` of build 10132, with a database and, beside it, the record of a
    /// `lungfish build-db taxtriage <batch> --force` run of `databaseRecord`, with `--no-cleanup` when `noCleanup` is true.
    private func serialBatchFolder(databaseRecord appVersion: String, noCleanup: Bool, root: String? = nil) throws -> URL {
        let batch = try makeTaxTriageResultFolder(
            record: "Lungfish 2026.10.21 (10132)", marks: [:], workflow: root ?? serialBatch
        )
        let argv = ["lungfish-cli", "build-db", "taxtriage", batch.path, "--force"] + (noCleanup ? ["--no-cleanup"] : [])
        var build = ProvenanceEnvelope.fixture(workflowName: "lungfish build-db taxtriage", argv: argv)
        build.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: appVersion)
        let sidecar = ProvenanceRecorder.fileSidecarURL(for: batch.appendingPathComponent("taxtriage.sqlite"))
        try ProvenanceJSON.encoder.encode(build).write(to: sidecar)
        return batch
    }
}
