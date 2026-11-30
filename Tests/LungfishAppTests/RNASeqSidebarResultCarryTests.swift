// RNASeqSidebarResultCarryTests.swift - A result selected in the sidebar fills the RNA-seq rows of the dialog (W4-2, RNASEQ-WORKFLOW-SIDEBAR-RESULT-NOT-CARRIED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The export row takes one or more `.lungfishrnaseq` results and the pseudobulk row takes one single-cell result. A person who has
// selected a result in the sidebar finds it already chosen, as a selected FASTQ bundle is. The selection is resolved from sidebar
// items as the Tools menu does, and the state is built from it, both for a new window and for an open one.

import Foundation
import XCTest
import LungfishCore
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishWorkflow

@MainActor
final class RNASeqSidebarResultCarryTests: XCTestCase {
    private let one = URL(fileURLWithPath: "/tmp/sidebar-carry/Analyses/one.lungfishrnaseq", isDirectory: true).standardizedFileURL
    private let two = URL(fileURLWithPath: "/tmp/sidebar-carry/Analyses/two.lungfishrnaseq", isDirectory: true).standardizedFileURL

    private func selection(of urls: [URL]) -> WorkflowSidebarInputSelection {
        let items = urls.map { SidebarItem(title: $0.deletingPathExtension().lastPathComponent, type: .registeredBundle, url: $0) }
        return WorkflowSidebarInputSelection.resolve(items: items, projectURL: nil)
    }

    private func makeState(selecting urls: [URL]) -> WorkflowOperationDialogState {
        let defaults = makeTestDefaultsSuite(prefix: "RNASeqSidebarResultCarryTests").defaults
        return WorkflowOperationDialogState(
            projectURL: nil,
            sidebarInputSelection: urls.isEmpty ? nil : selection(of: urls),
            initialToolID: WorkflowLibraryCatalog.rnaSeqPseudobulkID,
            enablementStore: WorkflowLibraryEnablementStore(userDefaults: defaults),
            packageStore: WorkflowLibraryImportedPackageStore(userDefaults: defaults))
    }

    func testOneSelectedResultFillsTheExportAndThePseudobulkRows() {
        let state = makeState(selecting: [one])
        XCTAssertEqual(state.rnaSeqExport.resultURLs, [one])
        XCTAssertEqual(state.rnaSeqPseudobulk.resultURL, one)
    }

    func testSeveralSelectedResultsFillTheExportRowAndLeaveThePseudobulkRowToThePerson() {
        let state = makeState(selecting: [one, two])
        XCTAssertEqual(state.rnaSeqExport.resultURLs, [one, two])
        XCTAssertNil(state.rnaSeqPseudobulk.resultURL, "the pseudobulk row takes one single-cell result, so it is not guessed from several")
    }

    /// The Tools menu hands the dialog the selection only when it holds a read, a folder or a result, so a person who has selected
    /// one result and nothing else gets it chosen (F1 of the W4-2 report).
    func testTheToolsMenuKeepsASelectionThatHoldsOnlyAResult() {
        let items = [SidebarItem(title: "one", type: .registeredBundle, url: one)]
        let resolution = AppDelegate.resolveWorkflowSidebarInputSelectionForOperations(items: items, projectURL: nil)
        XCTAssertEqual(resolution.sidebarInputSelection?.rnaSeqResultURLs, [one])
    }

    func testAnOpenDialogTakesTheResultOfTheNextSelection() {
        let state = makeState(selecting: [])
        state.configureProject(projectURL: nil, selectedReadURLs: [], sidebarInputSelection: selection(of: [two]))
        XCTAssertEqual(state.rnaSeqExport.resultURLs, [two])
        XCTAssertEqual(state.rnaSeqPseudobulk.resultURL, two)
    }
}
