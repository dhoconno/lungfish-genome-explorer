// BuildDbTaxTriageCarriedCleanupReplayTests.swift - A replay script never runs the cleanup a rebuild carried
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// REPLAY-SCRIPT-CARRIED-TT-CLEANUP-STEP (backlog zero, lane W3B-2, probe). A rebuild keeps the earlier build-db run whose
// cleanup deleted `top/` as the step `lungfish build-db taxtriage earlier cleanup`, which holds that run's argv
// (`AffectedResults+S1Sweep.swift`, `carryingTheLegacyCleanup`), and the exporter takes the record's steps
// (`ProvenanceExporter.swift`, `mergeProvenanceChain`). The probe asks whether a replay script made from the rebuilt
// database's record, or from the folder's root record, runs that earlier `build-db taxtriage ... --force` again.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishIO
@testable import LungfishWorkflow

final class BuildDbTaxTriageCarriedCleanupReplayTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "build-db-taxtriage-carried-cleanup-replay")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    func testAReplayScriptOfARecountRunsOnlyTheRecountAndNotTheCarriedCleanup() async throws {
        let folder = root.appendingPathComponent("taxtriage", isDirectory: true)
        try FileManager.default.copyItem(
            at: BuildDbStreamCapture.fixturesFolder.appendingPathComponent("taxtriage-mini", isDirectory: true), to: folder
        )
        try FileManager.default.removeItem(at: folder.appendingPathComponent("minimap2", isDirectory: true))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("top", isDirectory: true))
        var older = ProvenanceEnvelope.fixture(
            workflowName: "lungfish build-db taxtriage", argv: ["lungfish-cli", "build-db", "taxtriage", folder.path, "--force"]
        )
        older.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: "Lungfish 2026.11.16 (14223)")
        let rootRecord = folder.appendingPathComponent(ProvenanceRecorder.provenanceFilename)
        let databaseRecord = ProvenanceRecorder.fileSidecarURL(for: folder.appendingPathComponent("taxtriage.sqlite"))
        try ProvenanceJSON.encoder.encode(older).write(to: rootRecord)
        try ProvenanceJSON.encoder.encode(older).write(to: databaseRecord)

        try await BuildDbCommand.TaxTriageSubcommand.parse([folder.path, "--force", "--no-cleanup"]).run()

        var commands: [String: [String]] = [:]
        var carried: [String: Bool] = [:]
        for (name, url) in [("database", databaseRecord), ("root", rootRecord)] {
            let envelope = try XCTUnwrap(ProvenanceRecorder.loadEnvelope(fromSidecar: url), name)
            carried[name] = envelope.steps.contains { $0.toolName == AffectedResults.legacyCleanupCarriedStep }
            let bundle = try ProvenanceExporter(signingProvider: nil).exportBundle(
                envelope, format: .shell, to: root.appendingPathComponent("replay-\(name)"), sourceSidecarURL: url,
                allowUnpinned: true
            )
            let script = try String(contentsOf: bundle.primaryArtifactURL, encoding: .utf8)
            commands[name] = script.replacingOccurrences(of: "\\\n", with: " ").split(separator: "\n").map(String.init)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") && $0.contains("build-db") }
        }

        XCTAssertEqual(carried, ["database": true, "root": true], "each record carries the earlier cleanup")
        for (name, lines) in commands {
            XCTAssertEqual(lines.count, 1, "\(name): one build-db command, the recount's: \(lines)")
            XCTAssertTrue(lines.allSatisfy { $0.contains("--no-cleanup") }, "\(name): no earlier --force run: \(lines)")
        }
    }
}
