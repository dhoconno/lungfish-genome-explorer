// RNASeqCellMapComputeStepLinesTests.swift - The route's own lines reach the output of rnaseq cell-map compute (backlog-zero lane W4-3, row CELLMAP-COMPUTE-STEP-LINES)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A run of minutes printed one line and then nothing, since the leaf passed the writer's `step` and never a `log` for the
// lines the route writes to stderr. A stand-in launch whose stderr handler gets a line shows where the line goes. With
// events on, the lines are events only; without events, they are human lines on standard output (X9-8 review SF-1).

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqCellMapComputeStepLinesTests: XCTestCase {
    static let routeLine = "embed.py: [12:00:00] x"

    /// A stand-in run whose route writes `routeLine` to stderr, with events on or off.
    func standInRun(json: Bool) async throws -> ImportStreamCapture.Output {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let result = try CellMapImportFixture.result(CellMapImportFixture.starsolo, in: scratch.root)
        let output = scratch.root.appendingPathComponent("Analyses/umap.lungfishrnaseq", isDirectory: true)
        let command = try RNASeqCellMapComputeSubcommand.parse([result.path, "--output", output.path] + (json ? ["--format", "json"] : []))
        let inner = ComputeStandIn.launch(record: try ComputeStandIn.pinRecord, seen: ComputeLaunchSeen())
        let launch: RNASeqCellMapCompute.Launch = { arguments, environment, stderr in
            stderr(Self.routeLine)
            return try await inner(arguments, environment, stderr)
        }
        return try await ImportStreamCapture.capture(in: scratch) {
            try await command.run(launch: launch)
            fflush(stdout)
        }
    }

    func testEachStderrLineOfTheRouteReachesTheEventStreamOnce() async throws {
        let captured = try await standInRun(json: true)
        XCTAssertNil(captured.thrown, "the stand-in run failed: \(String(describing: captured.thrown))")
        XCTAssertTrue(captured.standardOutput.contains { $0.contains(Self.routeLine) },
                      "no event holds the route's line: \(captured.standardOutput)")
        XCTAssertFalse(captured.standardError.contains { $0.contains(Self.routeLine) },
                       "the route's line is also on standard error, so the Operations log shows it twice")
    }

    func testARunWithoutEventsPrintsTheRouteLineOnStandardOutput() async throws {
        let captured = try await standInRun(json: false)
        XCTAssertNil(captured.thrown, "the stand-in run failed: \(String(describing: captured.thrown))")
        XCTAssertTrue(captured.standardOutput.contains { $0.contains(Self.routeLine) }, "\(captured.standardOutput)")
    }
}
