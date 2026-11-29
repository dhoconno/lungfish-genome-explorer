// RNASeqCellMapSelectRowTests.swift - The Operations row and the words of a cell map's select step
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog rows CELLMAP-PSEUDOBULK-SELECT-ROW-TITLE and CELLMAP-SELECT-TABLE-MISSING-WORDS. Pseudobulk Selected Cells… begins its
// select step on a row named for that action, and Save Selection as Labels Table… keeps its own title. The runner here is
// `/usr/bin/false`, so no leaf runs and the test needs no built `lungfish-cli`.

import Foundation
import XCTest
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishKitTestSupport
import LungfishRNASeqUI
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class RNASeqCellMapSelectRowTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-cell-map-select-row") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private static let falseTool = URL(fileURLWithPath: "/usr/bin/false")
    private let form = RNASeqCellMapSelect.Form.labels(set: "clusters", labels: ["1"])

    func testThePseudobulkPathsSelectRowIsTitledPseudobulkSelectedCellsAndTheSaveRowKeepsItsTitle() async throws {
        let analyses = root.appendingPathComponent("Analyses", isDirectory: true)
        let map = analyses.appendingPathComponent("map1.lungfishrnaseq", isDirectory: true)
        let parent = analyses.appendingPathComponent("cells.lungfishrnaseq", isDirectory: true)
        let output = analyses.appendingPathComponent("selected.lungfishrnaseq", isDirectory: true)
        let request = RNASeqPseudobulkRunRequest(
            resultURL: parent, labelsURL: RNASeqPseudobulkSelection.tableURL(besideOutput: output), outputURL: output,
            selection: RNASeqPseudobulkSelection(RNASeqEmbeddingSelectionRequest(
                cellMapURL: map, cellMapName: "map1", parentURL: parent, embedding: "UMAP", form: form, count: 40, underTenWords: [])))
        let reporter = RecordingOperationReporter()
        let launched = try XCTUnwrap(RNASeqLeafRoute.launchPseudobulkOfSelection(
            request, operations: reporter, makeRunner: { CLIViewerExportRunner(cliURLOverride: Self.falseTool) }))
        let first = try XCTUnwrap(reporter.items.first)
        XCTAssertEqual(first.id, launched.selectID)
        XCTAssertEqual(first.title, RNASeqCellMapSelectWords.pseudobulkTitle, "the first row is named for the action the person chose")
        XCTAssertEqual(first.initialDetail, "Selecting cells of map1.lungfishrnaseq in UMAP to pseudobulk")
        _ = await launched.task.value

        let save = RNASeqCellMapSelectRunRequest(cellMapURL: map, embedding: "UMAP", form: form, outputURL: root.appendingPathComponent("saved.tsv"))
        let saveReporter = RecordingOperationReporter()
        let saving = try XCTUnwrap(RNASeqLeafRoute.launchSelect(save, operations: saveReporter, runner: CLIViewerExportRunner(cliURLOverride: Self.falseTool)))
        XCTAssertEqual(saveReporter.items.first?.title, RNASeqCellMapSelectWords.title)
        XCTAssertEqual(saveReporter.items.first?.initialDetail, "Selecting cells of map1.lungfishrnaseq in UMAP")
        _ = await saving.task.value
    }
}
