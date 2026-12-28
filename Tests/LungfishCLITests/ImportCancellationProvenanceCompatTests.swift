// ImportCancellationProvenanceCompatTests.swift - Facts recorded for an import cancelled before publication
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class ImportCancellationProvenanceCompatTests: XCTestCase {
    /// Exercise the same finish call as import cz-id on a project with no prior history.
    func testCancelledImportPreservesRecordedFacts() async throws {
        try XCTSkipIf(
            ProvenanceSigningConfiguration.defaultProvider() != nil,
            "A provenance signing key is set, so the writer would sign the record"
        )
        let project = try ProvenanceCompatScenarios.makeProject()
        defer { project.cleanup() }
        let input = try project.folder("Inputs/export")
        let code = await ImportCancellation.finish(
            emitter: ImportCLIEventEmitter(enabled: false),
            command: "import cz-id",
            parameters: ["input": .file(input), "project": .file(project.root)],
            recordDirectory: project.root,
            startedAt: Date()
        )
        XCTAssertEqual(code.rawValue, 125)

        let facts = try ProvenanceCompatFacts.project(
            sidecar: project.root.appendingPathComponent(".lungfish-provenance.json"),
            projectRoot: project.root
        )
        XCTAssertEqual(facts.decodedBy, .envelope)
        XCTAssertTrue(facts.strictAccepts)
        XCTAssertNil(facts.embeddedRunStatus)
        XCTAssertFalse(facts.opsStats.decodesAsWorkflowRun)
        XCTAssertEqual(facts.opsStats.completedRunCount, 0)
        XCTAssertEqual(facts.status, "cancelled")
        XCTAssertEqual(facts.readStatus, "cancelled")
        XCTAssertEqual(facts.exitStatus, 125)
        XCTAssertEqual(facts.stderr, "Import cancelled. Nothing was published.")
        XCTAssertEqual(facts.workflowName, "lungfish import cz-id")
        XCTAssertEqual(facts.toolName, facts.workflowName)
        XCTAssertEqual(facts.toolVersion, LungfishCLI.configuration.version)
        XCTAssertTrue(facts.files.isEmpty && facts.outputs.isEmpty)
        XCTAssertNil(facts.output)

        let options: ProvenanceCompatFacts.Value = .object([
            "input": .object(["type": .string("file"), "value": .string("<project>/Inputs/export")]),
            "project": .object(["type": .string("file"), "value": .string("<project>")]),
        ])
        XCTAssertEqual(facts.explicitOptions, options)
        XCTAssertEqual(facts.defaultOptions, .object([:]))
        XCTAssertEqual(facts.resolvedDefaultOptions, options)
        XCTAssertEqual(facts.legacyRunParameters, options)

        // finish records this process's argument tail. Compare it without printing the test runner's paths.
        let normalize = ProvenanceCompatFacts.PathNormalizer(projectRoot: project.root)
        // The test host may pass paths outside the project. Round-trip just that supplied tail
        // through the portable path codec before comparing every argument in all three views.
        let sidecar = project.root.appendingPathComponent(".lungfish-provenance.json")
        let supplied = try JSONEncoder().encode(Array(CommandLine.arguments.dropFirst()))
        let portable = PortablePath.sanitizeJSON(supplied, forFileAt: sidecar)
        let resolved = PortablePath.resolveJSON(portable, forFileAt: sidecar)
        let tail = try JSONDecoder().decode([String].self, from: resolved)
        XCTAssertEqual(tail.count, CommandLine.arguments.count - 1)
        let argv = ["lungfish-cli"] + tail.map { normalize($0) }
        XCTAssertTrue(facts.argv == argv && facts.durableReplayArgv == argv)
        XCTAssertEqual(facts.steps.count, 1)
        let step = try XCTUnwrap(facts.steps.first)
        XCTAssertEqual(step.toolName, facts.toolName)
        XCTAssertEqual(step.toolVersion, facts.toolVersion)
        XCTAssertTrue(step.argv == argv && step.durableReplayArgv == nil)
        XCTAssertTrue(step.reproducibleCommand == facts.reproducibleCommand)
        XCTAssertEqual(step.exitStatus, 125)
        XCTAssertEqual(step.stderr, facts.stderr)
        XCTAssertTrue(step.inputs.isEmpty && step.outputs.isEmpty && step.dependsOn.isEmpty)
        XCTAssertEqual(step.resolvedOptions, .object([:]))
        XCTAssertEqual(facts.legacyRunSteps.count, 1)
        let legacy = try XCTUnwrap(facts.legacyRunSteps.first)
        XCTAssertTrue(facts.canonicalRunSteps == facts.legacyRunSteps)
        XCTAssertTrue(legacy.command == argv)
        XCTAssertEqual(legacy.exitCode, 125)
    }
}
