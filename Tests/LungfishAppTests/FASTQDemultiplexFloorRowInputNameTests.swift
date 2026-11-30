// FASTQDemultiplexFloorRowInputNameTests.swift - The floor's line names the input when a run made more than one command
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane W3-3, row DEMUX-FLOOR-ROW-LOG-WORDS. A demultiplex of two inputs runs one command an input, each into
// `<run>/<input name>`. The line named a barcode with its input only when more than one record held a floor, so two
// commands where one wrote none (the Read Names route writes no `chanceFloor` block) read `S2 (2 reads)`, and a person
// could not tell which input held S2. These results have the shape of `FASTQDemultiplexFloorRoutesTests` and need no tool.

import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishWorkflow

final class FASTQDemultiplexFloorRowInputNameTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "floor-row-input-name")
    }

    override func tearDown() {
        if let root { TestTempDirectory.cleanup(root) }
        super.tearDown()
    }

    /// A record in `folder` like the one `fastq demultiplex` writes, with a `chanceFloor` block that names `within`, or
    /// none (a run of the Read Names route).
    private func writeRecord(in folder: URL, engine: String, within: [String: Int]?) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent("reads.fastq")
        try "@r1\nACGT\n+\nIIII\n".write(to: output, atomically: true, encoding: .utf8)
        var parameters: [String: ParameterValue] = ["engine": .string(engine)]
        if let within {
            parameters["chanceFloor"] = .dictionary([
                "kitTail": .number(1e-6), "chanceTrials": .integer(2_000), "null": .string("start-composition"),
                "margin": .number(1), "compositionReads": .integer(0),
                "barcodesWithinChance": .dictionary(within.mapValues { ParameterValue.integer($0) }),
            ])
        }
        let argv = ["lungfish-cli", "fastq", "demultiplex", "reads.fastq", "--output", folder.path]
        let envelope = try ProvenanceRunBuilder(
            workflowName: "lungfish fastq demultiplex", workflowVersion: "2026.11",
            toolName: "lungfish fastq demultiplex", toolVersion: "2026.11"
        )
        .argv(argv)
        .options(explicit: parameters, defaults: [:], resolved: parameters)
        .output(output, format: .fastq, role: .output)
        .step(ProvenanceStep(
            toolName: "lungfish fastq demultiplex", toolVersion: "2026.11", argv: argv,
            outputs: [try ProvenanceFileDescriptor.file(url: output, format: .fastq, role: .output)],
            exitStatus: 0, wallTimeSeconds: 1
        ))
        .runtime(ProvenanceRuntimeIdentity())
        .complete(exitStatus: 0, startedAt: Date(timeIntervalSince1970: 80), endedAt: Date(timeIntervalSince1970: 81))
        try ProvenanceWriter(signingProvider: nil).write(envelope, to: folder)
    }

    private func demultiplex(_ inputs: [URL]) -> FASTQOperationLaunchRequest {
        .derivative(
            request: .demultiplex(
                kitID: "sheet", customCSVPath: root.appendingPathComponent("sheet.csv").path, location: "bothends",
                symmetryMode: nil, maxDistanceFrom5Prime: 0, maxDistanceFrom3Prime: 0, errorRate: 0.15, engine: .cutadapt,
                trimBarcodes: true, sampleAssignments: nil, kitOverride: nil
            ),
            inputURLs: inputs, outputMode: .perInput
        )
    }

    /// Two inputs per input: poolA wrote no floor and poolB wrote one that names S2. Both inputs have an S2 folder, so the
    /// line names the input whose folder holds the barcode though only one record holds a floor. At the base it read
    /// `S2 (2 reads)`. The row and the Log carry the same line.
    func testTwoCommandsWhereOneWroteNoFloorNameTheInputOfTheOneThatDid() throws {
        let run = root.appendingPathComponent("Analyses/demultiplex-run", isDirectory: true)
        try writeRecord(in: run.appendingPathComponent("poolA"), engine: "header-index", within: nil)
        try writeRecord(in: run.appendingPathComponent("poolB"), engine: "cutadapt", within: ["S2": 2])
        let inputs = ["poolA", "poolB"].map { root.appendingPathComponent("\($0).lungfishfastq", isDirectory: true) }
        let invocations = try inputs.map { input in
            try FASTQOperationCLIInvocationBuilder().buildInvocation(
                for: demultiplex([input]),
                outputTargetPath: run.appendingPathComponent(input.deletingPathExtension().lastPathComponent).path
            )
        }
        let result = FASTQOperationExecutionResult(
            resolvedRequest: demultiplex(inputs), executedInvocations: invocations, importedURLs: [run], groupedContainerURL: nil
        )

        let line = try XCTUnwrap(FASTQDemultiplexChanceNotice.floorNotice(for: result))
        XCTAssertTrue(line.hasPrefix("Could be chance matches: S2 in poolB (2 reads). "), line)
        XCTAssertEqual(FASTQDemultiplexChanceNotice.rowNotice(for: result)?.message, line)
    }
}
