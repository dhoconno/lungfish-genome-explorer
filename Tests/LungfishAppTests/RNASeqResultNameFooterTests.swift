// RNASeqResultNameFooterTests.swift - The footer says the result name rule before Run (X9-6, RNASEQ-DIALOG-NAME-RULE-LATE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The writer refuses a result name that the sample-name rule would change (`RNASeqResultWriter.checkFolderName`), and the CLI
// reaches that refusal only after Run, so a pane's typed name came back as a row that failed. The footer of the pseudobulk and
// Import Embedding rows now shows the writer's own words while Run is off, as it shows the words for a folder that exists.

import Foundation
import XCTest
import LungfishCore
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishWorkflow

@MainActor
final class RNASeqResultNameFooterTests: XCTestCase {
    private var scratch: URL!
    private let single = URL(fileURLWithPath: "/tmp/name-footer/Analyses/cells.lungfishrnaseq", isDirectory: true)
    private let labels = URL(fileURLWithPath: "/tmp/name-footer/labels.tsv")
    private let projection = URL(fileURLWithPath: "/tmp/name-footer/projection.csv")

    override func setUpWithError() throws {
        scratch = try TestTempDirectory.make(prefix: "rnaseq-name-footer")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(scratch)
    }

    private func makeState(_ toolID: String) -> WorkflowOperationDialogState {
        let defaults = makeTestDefaultsSuite(prefix: "RNASeqResultNameFooterTests").defaults
        return WorkflowOperationDialogState(
            projectURL: nil, initialToolID: toolID,
            enablementStore: WorkflowLibraryEnablementStore(userDefaults: defaults),
            packageStore: WorkflowLibraryImportedPackageStore(userDefaults: defaults))
    }

    private func pseudobulkState() -> WorkflowOperationDialogState {
        let state = makeState(WorkflowLibraryCatalog.rnaSeqPseudobulkID)
        state.rnaSeqPseudobulk.resultURL = single
        state.rnaSeqPseudobulk.labelsURL = labels
        state.setOutputDirectory(scratch)
        return state
    }

    private func importState() -> WorkflowOperationDialogState {
        let state = makeState(WorkflowLibraryCatalog.rnaSeqCellMapImportID)
        state.rnaSeqCellMapImport.resultURL = single
        state.rnaSeqCellMapImport.coordinateURLs = [projection]
        state.setOutputDirectory(scratch)
        return state
    }

    /// The writer's own words for `a:b`, which its rule would write as `a_b`.
    private var writerWords: String {
        RNASeqResultWriterError.folderNameWouldChange(name: "a:b.lungfishrnaseq", suggested: "a_b.lungfishrnaseq").errorDescription ?? ""
    }

    func testThePseudobulkFooterShowsTheWritersWordsForANameTheRuleWouldChange() {
        let state = pseudobulkState()
        state.outputName = "a:b"
        XCTAssertEqual(state.readinessText, writerWords)
        XCTAssertFalse(state.isRunEnabled, "Run stays off until the name passes the rule")
        state.outputName = "a_b"
        XCTAssertEqual(state.readinessText, WorkflowOperationDialogState.rnaSeqReadyText)
        XCTAssertTrue(state.isRunEnabled)
    }

    func testTheImportEmbeddingFooterShowsTheWritersWordsForANameTheRuleWouldChange() {
        let state = importState()
        state.outputName = "a:b"
        XCTAssertEqual(state.readinessText, writerWords)
        XCTAssertFalse(state.isRunEnabled, "Run stays off until the name passes the rule")
        state.outputName = "a_b"
        XCTAssertEqual(state.readinessText, WorkflowOperationDialogState.rnaSeqReadyText)
        XCTAssertTrue(state.isRunEnabled)
    }

    /// A name that passes the rule and names a folder that exists keeps the words it has, and the name rule never answers for it.
    func testAFolderThatExistsKeepsItsOwnWords() throws {
        try FileManager.default.createDirectory(
            at: scratch.appendingPathComponent("pb.lungfishrnaseq", isDirectory: true), withIntermediateDirectories: true)
        let state = pseudobulkState()
        state.outputName = "pb"
        XCTAssertEqual(state.readinessText, "pb.lungfishrnaseq already exists in the output directory. Enter another name.")
    }

    /// The footer and the writer agree on every name, so the footer says the rule's words exactly when `checkFolderName` throws.
    func testTheFooterAgreesWithTheWritersOwnCheckOnEachName() {
        let names = ["cell-map", "pseudobulk", "S-1", "a.b", "a:b", "what?", "my run", "map 2", "x/y", "-lead", "trail-", "a_b-2"]
        for name in names {
            let folder = WorkflowOperationDialogState.pseudobulkFolderName(for: name)
            var expected = WorkflowOperationDialogState.rnaSeqReadyText
            do {
                try RNASeqResultWriter.checkFolderName(scratch.appendingPathComponent(folder, isDirectory: true))
            } catch {
                expected = error.localizedDescription
            }
            let pseudobulk = pseudobulkState()
            pseudobulk.outputName = name
            XCTAssertEqual(pseudobulk.readinessText, expected, "pseudobulk, \(name)")
            let embedding = importState()
            embedding.outputName = name
            XCTAssertEqual(embedding.readinessText, expected, "Import Embedding, \(name)")
        }
    }
}
