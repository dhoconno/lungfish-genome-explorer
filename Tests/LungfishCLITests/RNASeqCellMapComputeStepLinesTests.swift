// RNASeqCellMapComputeStepLinesTests.swift - The route's own lines reach the output of rnaseq cell-map compute (backlog-zero lane W4-3, row CELLMAP-COMPUTE-STEP-LINES)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A run of minutes printed one line and then nothing, since the leaf passed the writer's `step` and never a `log` for the
// lines the route writes to stderr. A stand-in launch whose stderr handler gets a line shows where the line goes.

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqCellMapComputeStepLinesTests: XCTestCase {
    func testEachStderrLineOfTheRouteReachesTheEventStreamAndTheHumanLines() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let result = try CellMapImportFixture.result(CellMapImportFixture.starsolo, in: scratch.root)
        let output = scratch.root.appendingPathComponent("Analyses/umap.lungfishrnaseq", isDirectory: true)
        let command = try RNASeqCellMapComputeSubcommand.parse([result.path, "--output", output.path, "--format", "json"])
        let inner = ComputeStandIn.launch(record: try ComputeStandIn.pinRecord, seen: ComputeLaunchSeen())
        let routeLine = "embed.py: [12:00:00] x"
        let launch: RNASeqCellMapCompute.Launch = { arguments, environment, stderr in
            stderr(routeLine)
            return try await inner(arguments, environment, stderr)
        }
        let captured = try await ImportStreamCapture.capture(in: scratch) { try await command.run(launch: launch) }
        XCTAssertNil(captured.thrown, "the stand-in run failed: \(String(describing: captured.thrown))")
        XCTAssertTrue(captured.standardOutput.contains { $0.contains(routeLine) },
                      "no event holds the route's line: \(captured.standardOutput)")
        XCTAssertTrue(captured.standardError.contains { $0.contains(routeLine) },
                      "no human line holds the route's line: \(captured.standardError)")
    }
}
