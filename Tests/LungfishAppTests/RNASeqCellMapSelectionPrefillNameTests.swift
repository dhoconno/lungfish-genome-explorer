// RNASeqCellMapSelectionPrefillNameTests.swift - The name of the pseudobulk pane after Pseudobulk Selected Cells (X5-7B)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X5-7B, row CELLMAP-SELECTION-PREFILL-NAME-REFUSED. `RNASeqCellMapSelectRun.fill` prefilled the pane's name
// as `<cell map> selected`, a name with a space. The pseudobulk command refuses a name whose stem the sample sanitizer would change
// (`RNASeqResultWriter.checkFolderName`, which `RNASeqPseudobulk.checkOutput` runs first), and the pane's readiness text does not
// look at that rule. So the first Run from a selection with the default name ended refused. The prefill is now a name the rule
// accepts, whatever characters the cell map's own name holds.

import Foundation
import XCTest
import LungfishKitTestSupport
import LungfishRNASeqUI
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishWorkflow

@MainActor
final class RNASeqCellMapSelectionPrefillNameTests: XCTestCase {
    private let parent = URL(fileURLWithPath: "/tmp/pb-project/Analyses/cells.lungfishrnaseq", isDirectory: true)
    private let map = URL(fileURLWithPath: "/tmp/pb-project/Analyses/map1.lungfishrnaseq", isDirectory: true)

    /// The pseudobulk pane after Pseudobulk Selected Cells on a cell map whose manifest name is `name`.
    private func filled(by name: String) -> WorkflowOperationDialogState {
        let suite = makeTestDefaultsSuite(prefix: "RNASeqCellMapSelectionPrefillNameTests")
        let state = WorkflowOperationDialogState(
            projectURL: nil, initialToolID: WorkflowLibraryCatalog.rnaSeqPseudobulkID,
            enablementStore: WorkflowLibraryEnablementStore(userDefaults: suite.defaults),
            packageStore: WorkflowLibraryImportedPackageStore(userDefaults: suite.defaults))
        RNASeqCellMapSelectRun.fill(state, with: RNASeqEmbeddingSelectionRequest(
            cellMapURL: map, cellMapName: name, parentURL: parent, embedding: "UMAP", form: .labels(set: "clusters", labels: ["2"]),
            count: 412, underTenWords: []))
        return state
    }

    /// The probe of the row. The output folder the pane would hand to the CLI must pass the rule the writer runs before any file is made.
    func testTheDefaultNameOfASelectionPassesThePseudobulkWritersNameRule() throws {
        for name in ["pbmc-map", "Smoke cell map", "T/NK cells (v2): UMAP", "???"] {
            let state = filled(by: name)
            XCTAssertEqual(state.rnaSeqReadinessText, WorkflowOperationDialogState.rnaSeqReadyText, "the pane is ready for the cell map \(name)")
            let request = try state.makeRNASeqPseudobulkRequest()
            XCTAssertNoThrow(
                try RNASeqResultWriter.checkFolderName(request.outputURL),
                "the name \(state.outputName) that the cell map \(name) prefills is refused by the writer")
        }
    }

    /// The words of the field. A clean name stays readable, and another name goes through the sanitizer the rule is made from.
    func testTheDefaultNameKeepsTheCellMapsNameAndEndsInSelected() {
        XCTAssertEqual(filled(by: "pbmc-map").outputName, "pbmc-map-selected")
        XCTAssertEqual(filled(by: "Smoke cell map").outputName, "Smoke_cell_map-selected")
    }
}
