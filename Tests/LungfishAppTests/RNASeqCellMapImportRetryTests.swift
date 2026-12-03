// RNASeqCellMapImportRetryTests.swift - Import Embedding after a refusal holds the last attempt (X9-6, CELLMAP-IMPORT-PANE-RESET)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Run hides the Workflow Operations window and the CLI's refusal shows only in an alert, so the person chooses Import Embedding
// again from the Tools menu, which hands the shared window `configure(...)`. The 10x-on-STARsolo case can be refused three times
// before the fourth run imports, so each of those openings must hold the result, the files, the settings and the folder of the
// attempt before it. The model of the pane lives as long as the window, and the folder name is the one value that the choice of
// the row used to reset to the row's default.

import Foundation
import XCTest
import LungfishCore
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishWorkflow

@MainActor
final class RNASeqCellMapImportRetryTests: XCTestCase {
    private var scratch: URL!
    private let result = URL(fileURLWithPath: "/tmp/import-retry/Analyses/starsolo.lungfishrnaseq", isDirectory: true)
    private let projection = URL(fileURLWithPath: "/tmp/import-retry/projection.csv")
    private let clusters = URL(fileURLWithPath: "/tmp/import-retry/clusters.csv")

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "rnaseq-import-retry")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(scratch)
    }

    private func makeState() -> WorkflowOperationDialogState {
        let defaults = makeTestDefaultsSuite(prefix: "RNASeqCellMapImportRetryTests").defaults
        return WorkflowOperationDialogState(
            projectURL: nil, initialToolID: WorkflowLibraryCatalog.rnaSeqCellMapImportID,
            enablementStore: WorkflowLibraryEnablementStore(userDefaults: defaults),
            packageStore: WorkflowLibraryImportedPackageStore(userDefaults: defaults))
    }

    /// The pane as a person fills it for 10x barcodes on a STARsolo result, the Barcodes setting already on, and a folder name of their own.
    private func fill(_ state: WorkflowOperationDialogState) {
        let model = state.rnaSeqCellMapImport
        model.resultURL = result
        model.coordinateURLs = [projection]
        model.clusterURLs = [clusters]
        model.labelColumnsText = "clusters"
        model.tool = "Seurat"
        model.toolVersion = "5.5.1"
        model.barcodeSuffix = .drop
        state.setOutputDirectory(scratch)
        state.outputName = "starsolo-map"
    }

    /// Run hides the window and the leaf refuses. Choosing Import Embedding again is `configure` with the row's id, the call
    /// `WorkflowOperationsWindowController.show` makes on a window that already exists. The alert of the refusal touches no state.
    func testReopeningImportEmbeddingAfterARefusalHoldsTheLastAttemptsInputs() throws {
        let state = makeState()
        let controller = WorkflowOperationsWindowController(
            projectURL: nil, routeContext: nil, selectedReadURLs: [], sidebarInputSelection: nil, initialToolID: nil,
            providedState: state, persistWindowFrame: false, appDelegate: nil)
        defer { controller.close() }
        fill(state)
        let attempt = try state.makeRNASeqCellMapImportRequest()
        let directory = state.outputDirectoryURL

        controller.window?.orderOut(nil)
        controller.configure(
            projectURL: nil, routeContext: nil, selectedReadURLs: [], sidebarInputSelection: nil,
            initialToolID: WorkflowLibraryCatalog.rnaSeqCellMapImportID)

        let model = state.rnaSeqCellMapImport
        XCTAssertEqual(state.selectedTool?.kind, .rnaSeqCellMapImport)
        XCTAssertEqual(model.resultURL, result, "the result")
        XCTAssertEqual(model.coordinateURLs, [projection], "the coordinates file")
        XCTAssertEqual(model.clusterURLs, [clusters], "the clusters file")
        XCTAssertEqual(model.labelColumns, ["clusters"], "the label columns")
        XCTAssertEqual(model.trimmedTool, "Seurat")
        XCTAssertEqual(model.trimmedToolVersion, "5.5.1")
        XCTAssertEqual(model.barcodeSuffix, .drop, "the Barcodes setting")
        XCTAssertEqual(state.outputDirectoryURL, directory, "the folder the cell map goes in")
        XCTAssertEqual(state.outputName, "starsolo-map", "the name of the cell map, which the choice of the row reset to cell-map")
        XCTAssertEqual(try state.makeRNASeqCellMapImportRequest(), attempt, "Run would send the request of the last attempt again")
    }

    /// Choosing another row still gives that row its own default name, and coming back to Import Embedding from it gives the
    /// row's default too, since only a second choice of the same row keeps the name.
    func testAnotherRowTakesItsOwnDefaultNameAndComingBackResetsTheName() {
        let state = makeState()
        fill(state)
        state.selectTool(WorkflowLibraryCatalog.rnaSeqExportID)
        XCTAssertEqual(state.outputName, "rnaseq-export")
        state.selectTool(WorkflowLibraryCatalog.rnaSeqCellMapImportID)
        XCTAssertEqual(state.outputName, "cell-map")
    }
}
