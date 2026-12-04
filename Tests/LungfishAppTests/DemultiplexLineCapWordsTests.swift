// DemultiplexLineCapWordsTests.swift - The help and the pane say before Run that a dual kit at Both Ends can be refused
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X14-4, row DEMUX-CAP-DIALOG-SILENT (S4, ruling UX-DEMUX-SIZE item 8). A dual-index run at Both Ends whose
// Cutadapt lines pass 6,000 is refused when Run starts, in under a second, and neither the Distance help nor the pane said so
// beforehand. The Distance help now gives the limit, and the pane gives one caption line under the Distance fields for a
// built-in dual kit at Both Ends.

import SwiftUI
import ViewInspector
import XCTest
import LungfishTestSupport
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
@testable import LungfishWorkflow

@MainActor
final class DemultiplexLineCapWordsTests: XCTestCase {
    private typealias Fx = OperationsDialogFixtures

    /// The pane's texts for a Cutadapt run of the built-in kit `kitID` at `location`.
    private func paneTexts(kitID: String, location: String = "bothends") throws -> [String] {
        let state = Fx.fastqState(.demultiplexBarcodes)
        state.demultiplexBarcodeSource = .builtinKit
        state.demultiplexKitID = kitID
        state.demultiplexEngine = .cutadapt
        state.demultiplexLocation = location
        return Fx.strings(
            try FASTQOperationToolPanes(state: state).inspect().findAll(ViewType.Text.self),
            normalizing: ["/tmp/reads.fastq", "/tmp"])
    }

    /// A built-in dual kit that Cutadapt searches by its barcodes at the read ends, so the Location and Distance fields apply.
    private func dualShortReadKitID() throws -> String {
        let kit = try XCTUnwrap(BarcodeKitRegistry.builtinKits().first {
            ($0.pairingMode == .fixedDual || $0.pairingMode == .combinatorialDual) && !$0.searchesFullPlatformConstruct
        }, "no built-in dual kit has Location and Distance fields")
        return kit.id
    }

    /// The figure the words state is the pipeline's own.
    func testTheWordsStateTheCapThePipelineEnforces() {
        XCTAssertEqual(DemultiplexingPipeline.observedPairLineCap, 6_000)
    }

    func testTheDistanceHelpSaysADualKitAtBothEndsIsRefusedPastTheCap() {
        let detail = LungfishHelpContent.fastqDemultiplexDistance.detail ?? ""
        XCTAssertTrue(detail.contains("6,000"), "the Distance help does not give the 6,000-line limit: \(detail)")
        XCTAssertTrue(detail.contains("Both Ends"), "the Distance help does not say where the limit applies: \(detail)")
    }

    func testThePaneSaysItBeforeRunForADualKitAtBothEnds() throws {
        let texts = try paneTexts(kitID: try dualShortReadKitID())
        XCTAssertTrue(texts.contains { $0.contains("6,000") }, "the pane does not give the 6,000-line limit: \(texts)")
    }

    /// The pane's other states are as they were, so the pane pins of `FASTQDemultiplexPaneTextTests` hold.
    func testThePaneSaysNothingOfItForASingleIndexKitOrForAnEndSearch() throws {
        let single = try paneTexts(kitID: FASTQDemultiplexPaneTextTests.truseq)
        XCTAssertFalse(single.contains { $0.contains("6,000") }, "a single-index kit got the dual-kit caption: \(single)")
        let oneEnd = try paneTexts(kitID: try dualShortReadKitID(), location: "fiveprime")
        XCTAssertFalse(oneEnd.contains { $0.contains("6,000") }, "a search at one end got the Both Ends caption: \(oneEnd)")
    }
}
