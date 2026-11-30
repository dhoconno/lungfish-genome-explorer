// RNASeqCellMapComputePackHowTests.swift - Without the pack, rnaseq cell-map compute says how to install it, and says it first (backlog-zero lane W4-3, row CELLMAP-COMPUTE-PACK-HOW)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// At a terminal the refusal named only Plugin Manager, and a "Computing a cell map of" line came before it because the check
// of the environment sat inside the launch. The words name `lungfish-cli conda install --pack single-cell`, and the check
// runs before the first line. The conda root here is an empty folder, so the pack's environment is missing.

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class RNASeqCellMapComputePackHowTests: XCTestCase {
    func testTheNotInstalledWordsNameTheInstallCommand() {
        let words = RNASeqCellMapComputeRefusal.notInstalled.errorDescription ?? ""
        XCTAssertTrue(words.contains("lungfish-cli conda install --pack single-cell"), words)
    }

    func testWithoutThePackNoStepLinePrecedesTheRefusalAndTheWordsNameTheCommand() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let result = try CellMapImportFixture.result(CellMapImportFixture.starsolo, in: scratch.root)
        let output = scratch.root.appendingPathComponent("Analyses/umap.lungfishrnaseq", isDirectory: true)
        let command = try RNASeqCellMapComputeSubcommand.parse([result.path, "--output", output.path])
        let manager = CondaManager(rootPrefix: scratch.root.appendingPathComponent("conda", isDirectory: true))
        let environment = await manager.environmentURL(named: RNASeqCellMapCompute.environmentName)
        let captured = try await ImportStreamCapture.capture(in: scratch) {
            try await command.run(launch: RNASeqCellMapCompute.condaLaunch(manager), environment: environment)
        }
        let lines = captured.standardOutput + captured.standardError
        XCTAssertFalse(lines.contains { $0.contains("Computing a cell map of") }, "a step line came before the refusal: \(lines)")
        XCTAssertTrue(lines.contains { $0.contains("lungfish-cli conda install --pack single-cell") }, "the words name no install command: \(lines)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), "a refused run wrote a cell map")
    }
}
