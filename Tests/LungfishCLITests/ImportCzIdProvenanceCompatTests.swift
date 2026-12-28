// ImportCzIdProvenanceCompatTests.swift - Successful project import before destination checks
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import CryptoKit
import Foundation
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ImportCzIdProvenanceCompatTests: XCTestCase {
    func testSuccessfulProjectImportPreservesRecordedFacts() async throws {
        try XCTSkipIf(
            ProvenanceSigningConfiguration.defaultProvider() != nil,
            "A provenance signing key is set, so the writer would sign the record"
        )
        let project = try ProvenanceCompatScenarios.makeProject()
        defer { project.cleanup() }
        let report = "sample_name\tproject_id\tpipeline_version\tnt_db_version\tnr_db_version\ttax_id\tname\trank\tnt_read_count\n"
            + "Original\tP1\t8.4\tnt_2025_12_01\tnr_2025_12_01\t1\troot\troot\t6\n"
            + "Original\tP1\t8.4\tnt_2025_12_01\tnr_2025_12_01\t900000001\tExample\tspecies\t3\n"
        let input = try ProvenanceCompatScenarios.write(report, to: project.root.appendingPathComponent("Inputs/taxon_report.tsv"))
        let command = try ImportCommand.CzIdSubcommand.parse([
            input.path, "--project", project.root.path, "--sample-name", "Trial", "--quiet",
        ])
        try await command.run()

        let bundle = project.root.appendingPathComponent("Classifications/Trial.lungfishtax", isDirectory: true)
        let facts = try ProvenanceCompatFacts.project(
            sidecar: bundle.appendingPathComponent(".lungfish-provenance.json"),
            projectRoot: project.root
        )
        XCTAssertEqual(facts.decodedBy, .envelope)
        XCTAssertTrue(facts.strictAccepts)
        XCTAssertNil(facts.embeddedRunStatus)
        XCTAssertFalse(facts.opsStats.decodesAsWorkflowRun)
        XCTAssertEqual(facts.opsStats.completedRunCount, 1)
        XCTAssertEqual(facts.status, "completed")
        XCTAssertEqual(facts.readStatus, "completed")
        XCTAssertEqual(facts.exitStatus, 0)
        XCTAssertNil(facts.stderr)
        XCTAssertEqual(facts.workflowName, "CZ-ID Import")
        XCTAssertEqual(facts.toolName, "lungfish import cz-id")
        XCTAssertEqual(facts.toolVersion, "8.4")

        let source = "<project>/Inputs/taxon_report.tsv"
        let output = "<project>/Classifications/Trial.lungfishtax"
        let argv = ["lungfish-cli", "import", "cz-id", source, "--project", "<project>", "--sample-name", "Trial"]
        XCTAssertEqual(facts.argv, argv)
        XCTAssertEqual(facts.durableReplayArgv, argv)
        XCTAssertEqual(facts.steps.count, 1)
        let step = try XCTUnwrap(facts.steps.first)
        XCTAssertEqual(step.toolName, facts.toolName)
        XCTAssertEqual(step.toolVersion, facts.toolVersion)
        XCTAssertEqual(step.argv, argv)
        XCTAssertNil(step.durableReplayArgv)
        XCTAssertEqual(step.reproducibleCommand, facts.reproducibleCommand)
        XCTAssertTrue(step.dependsOn.isEmpty)
        XCTAssertEqual(step.exitStatus, 0)
        XCTAssertNil(step.stderr)
        XCTAssertEqual(step.resolvedOptions, .object([:]))
        XCTAssertEqual(facts.legacyRunSteps.count, 1)
        XCTAssertEqual(facts.legacyRunSteps.first?.command, argv)
        XCTAssertEqual(facts.legacyRunSteps.first?.exitCode, 0)
        XCTAssertEqual(facts.canonicalRunSteps, facts.legacyRunSteps)

        let names = ["classification.kreport", "classification.czid.tsv", "cz-id-manifest.json", "classification-result.json"]
        typealias Value = ProvenanceCompatFacts.Value
        func field(_ type: String, _ value: String) -> Value {
            .object(["type": .string(type), "value": .string(value)])
        }
        let absent: Value = .object(["type": .string("null")])
        let defaults: [String: Value] = [
            "projectId": absent, "metadataPath": absent, "nonHostFastqPath": absent,
            "outputDefaults": field("string", names.joined(separator: ", ")),
        ]
        let explicit = defaults.merging([
            "project": field("file", "<project>"),
            "sampleName": field("string", "Trial"),
            "czIdSchemaVersion": field("string", "cz-id-taxon-report-v1"),
            "sourcePath": field("file", source),
            "outputBundle": field("file", output),
            "pipelineVersion": field("string", "8.4"),
            "ntDatabaseVersion": field("string", "nt_2025_12_01"),
            "nrDatabaseVersion": field("string", "nr_2025_12_01"),
            "projectId": field("string", "P1"),
            "reportPayload": field("file", output + "/classification.czid.tsv"),
            "outputDirectory": field("file", output),
        ]) { _, recorded in recorded }
        var resolved = explicit
        resolved["databaseIdentityStatus"] = field("string", "namedBySource")
        resolved["databaseIdentityNote"] = field("string", "The CZ-ID result states its NT and NR database versions and no checksum.")
        XCTAssertEqual(facts.defaultOptions, .object(defaults))
        XCTAssertEqual(facts.explicitOptions, .object(explicit))
        XCTAssertEqual(facts.resolvedDefaultOptions, .object(resolved))
        XCTAssertEqual(facts.legacyRunParameters, .object(explicit))

        XCTAssertEqual(step.inputs.map(\.path), [source])
        XCTAssertEqual(step.inputs.first?.role, "input")
        XCTAssertEqual(step.inputs.first?.format, FileFormat.text.rawValue)
        XCTAssertEqual(step.outputs.map(\.path), names.map { output + "/" + $0 })
        XCTAssertEqual(step.outputs.map(\.role), ["report", "output", "output", "output"])
        let formats: [FileFormat] = [.text, .text, .json, .json]
        XCTAssertEqual(step.outputs.compactMap(\.format), formats.map(\.rawValue))
        XCTAssertEqual(facts.files, step.inputs + step.outputs)
        XCTAssertEqual(facts.outputs, step.outputs)
        XCTAssertEqual(facts.output?.path, output + "/classification.kreport")
        XCTAssertEqual(facts.output?.sha256, step.outputs.first?.sha256)

        // Run-specific JSON bytes may change. Every digest must describe this run's file.
        let urls = [input] + names.map { bundle.appendingPathComponent($0) }
        for (record, url) in zip(facts.files, urls) {
            let data = try Data(contentsOf: url)
            XCTAssertFalse(data.isEmpty)
            XCTAssertEqual(record.size, UInt64(data.count))
            XCTAssertEqual(record.sha256, CryptoKit.SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
            if url == input || url.lastPathComponent == "classification.czid.tsv" {
                XCTAssertEqual(data, Data(report.utf8))
            }
        }
    }
}
