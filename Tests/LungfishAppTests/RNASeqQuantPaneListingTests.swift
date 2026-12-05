// RNASeqQuantPaneListingTests.swift - The Quantify pane says it is reading the sets while its read runs (RNASEQ-QUANT-PANE-DOWNLOAD-WHILE-LISTING)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Until the first read of the storage root ended, the pane told a person who has sets to download one and offered the
// Download button, since it tested only whether the list was empty. While a `refreshSets` read runs it now gives the plan
// sheet's `listingSetsMessage` in the Reference set group and in the readiness line. A model that was never refreshed
// keeps its words, which `OperationsDialogPaneOrderTests` and `OperationsDialogReadinessLineTests` pin.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp
@testable import LungfishIO

@MainActor
final class RNASeqQuantPaneListingTests: XCTestCase {
    private let project = URL(fileURLWithPath: "/tmp/quant-listing/project.lungfish", isDirectory: true)
    private let bundle = URL(fileURLWithPath: "/tmp/quant-listing/S1.\(FASTQBundle.directoryExtension)", isDirectory: true)

    private nonisolated static let held = ["set-a", "set-b"].map { RNASeqQuantReferenceSetChoice(id: $0, species: nil) }

    func testThePaneSaysItIsReadingTheSetsWhileTheReadRunsAndNeverOffersDownload() async throws {
        let state = OperationsDialogFixtures.fastqState(.rnaSeqQuant)
        let model = state.rnaSeqQuant
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        model.refreshSets(storageRoot: URL(fileURLWithPath: "/held")) { _ in
            release.wait()
            return Self.held
        }

        XCTAssertEqual(model.blockingMessage(inputs: [bundle], projectURL: project), RNASeqQuantDefaults.listingSetsMessage,
                       "while the sets are read the pane tells the person to download one")
        let texts = OperationsDialogFixtures.strings(
            try FASTQOperationToolPanes(state: state).inspect().findAll(ViewType.Text.self))
        XCTAssertTrue(texts.contains(RNASeqQuantDefaults.listingSetsMessage), "the Reference set group reads \(texts)")
        XCTAssertFalse(texts.contains(RNASeqQuantDefaults.noSetMessage), "the Reference set group reads \(texts)")
        XCTAssertFalse(texts.contains("Download Reference Set\u{2026}"), "the pane offers Download while it reads: \(texts)")

        release.signal()
        await model.setsRead?.value
        XCTAssertEqual(model.availableSets.map(\.id), ["set-a", "set-b"])
        XCTAssertEqual(model.blockingMessage(inputs: [bundle], projectURL: project), "Choose a reference set.")
    }

    /// A read that finds no set gives the words that send the person to Plugin Manager, once it has ended.
    func testARefreshThatFindsNoSetSaysToDownloadOneWhenItEnds() async throws {
        let model = RNASeqQuantDialogModel()
        model.refreshSets(storageRoot: URL(fileURLWithPath: "/empty")) { _ in [] }
        await model.setsRead?.value
        XCTAssertEqual(model.blockingMessage(inputs: [bundle], projectURL: project), RNASeqQuantDefaults.noSetMessage)
    }

    /// The first frame of a model that was never refreshed, which the Operations dialog pins hold.
    func testAModelThatWasNeverRefreshedKeepsTheNoSetWords() {
        let model = RNASeqQuantDialogModel()
        XCTAssertEqual(model.blockingMessage(inputs: [bundle], projectURL: project), RNASeqQuantDefaults.noSetMessage)
    }
}
