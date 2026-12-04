// DemuxDrawerStaleSequenceTests.swift - A changed Barcode ID clears its Sequence cell by one rule, and says so
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-9, ruling R-1 (DEMUX-DRAWER-STALE-SEQUENCE-RUNS-TYPED and DEMUX-DRAWER-ID-EDIT-CLEARS-SEQUENCE).
// The drawer cannot tell a sequence the person typed from one the kit wrote, so one question at the edit decides. When
// a new ID differs from the old one, the cell goes only if the old or the new ID names a barcode of the step's kit and the
// cell holds no sequence of the new barcode. A custom ID keeps what the person typed, an emptied ID keeps its cell, and a
// cell that goes is named on the status line, so no stale kit sequence runs as typed under another barcode.

import AppKit
import XCTest
import LungfishIO
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class DemuxDrawerStaleSequenceTests: XCTestCase {
    private static let d701 = "ATTACTCG"
    private static let d702 = "TCCGGAGA"

    /// A Demux tab on the default kit (TruSeq Single Index Set A) with the one row.
    private func drawer(row: FASTQSampleBarcodeAssignment) -> FASTQMetadataDrawerView {
        let drawer = FASTQMetadataDrawerView()
        drawer.selectDemuxTab()
        drawer.applySampleAssignmentsToCurrentStep([row])
        return drawer
    }

    /// The row Detect's Proceed writes for D701 on a single-index kit, the kit's sequence at both ends.
    private func kitRowDrawer() -> FASTQMetadataDrawerView {
        drawer(row: FASTQSampleBarcodeAssignment(
            sampleID: "D701", forwardBarcodeID: "D701", forwardSequence: Self.d701,
            reverseBarcodeID: "D701", reverseSequence: Self.d701
        ))
    }

    private static func views(in view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { views(in: $0) }
    }

    private func sampleTable(in drawer: FASTQMetadataDrawerView) throws -> NSTableView {
        try XCTUnwrap(
            Self.views(in: drawer).compactMap { $0 as? NSTableView }.first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
            "the Demux tab has no sample table"
        )
    }

    /// What the table does when a person ends typing in a cell: it hands the cell's text to its data source.
    private func type(_ text: String, intoColumn id: String, of drawer: FASTQMetadataDrawerView) throws {
        let table = try sampleTable(in: drawer)
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init(id)), "the Demux table has no \(id) column")
        drawer.tableView(table, setObjectValue: text, for: column, row: 0)
    }

    private func firstRow(of drawer: FASTQMetadataDrawerView) throws -> FASTQSampleBarcodeAssignment {
        try XCTUnwrap(drawer.currentMetadata().sampleAssignments.first, "the drawer holds no sample row")
    }

    /// Every text the drawer shows, which holds its status line.
    private func texts(in drawer: NSView) -> [String] {
        Self.views(in: drawer).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    /// A kit ID typed into an emptied ID cell, over a cell that holds a sequence no barcode of the kit has (one from another
    /// kit, kept through the change of ID), clears the cell, and the run no longer searches it under the new barcode.
    func testAKitIDTypedIntoAnEmptiedIDCellClearsAStaleSequence() throws {
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "truseq-single-a"))
        let stale = BarcodeKitRegistry.truseqSingleB.barcodes[0].i7Sequence
        XCTAssertFalse(
            kit.barcodes.contains { $0.i7Sequence.uppercased() == stale.uppercased() },
            "Precondition: \(stale) is no barcode of \(kit.displayName)"
        )
        let drawer = drawer(row: FASTQSampleBarcodeAssignment(sampleID: "S1", forwardSequence: stale))
        let table = try sampleTable(in: drawer)
        XCTAssertEqual(table.tableColumn(withIdentifier: .init("forwardSequence"))?.title, "5' Sequence", "the status words name this column")

        try type("D702", intoColumn: "forwardBarcodeID", of: drawer)

        let row = try firstRow(of: drawer)
        XCTAssertEqual(row.forwardBarcodeID, "D702")
        XCTAssertNil(row.forwardSequence, "the 5' cell kept \(row.forwardSequence ?? "") beside the kit barcode D702")
        let words = texts(in: drawer)
        XCTAssertTrue(
            words.contains("Updated sample 'S1'. Its 5' sequence was cleared, so the run uses D702's sequence from the kit."),
            "\(words)"
        )
    }

    /// A kit ID changed to a custom ID clears the cell, since the kit's sequence is no sequence of the custom ID, and the
    /// status line says to type the custom ID's own sequence in the cell.
    func testAKitIDChangedToACustomIDClearsAndSaysTypeTheSequence() throws {
        let drawer = kitRowDrawer()

        try type("custom-6", intoColumn: "forwardBarcodeID", of: drawer)

        let row = try firstRow(of: drawer)
        XCTAssertEqual(row.forwardBarcodeID, "custom-6")
        XCTAssertNil(row.forwardSequence, "the 5' cell kept the kit's sequence beside the custom ID")
        XCTAssertEqual(row.reverseSequence, Self.d701, "the 3' cell changed with the 5' Barcode ID")
        let words = texts(in: drawer)
        XCTAssertTrue(
            words.contains("Updated sample 'D701'. Its 5' sequence was cleared. Type the sequence of custom-6 in its 5' Sequence cell."),
            "\(words)"
        )
    }

    /// A kit ID changed to another kit ID clears the cell as it did, and the status line says the run takes the new
    /// barcode's sequence from the kit. The 3' end has its own words.
    func testAKitIDChangedToAnotherKitIDSaysTheRunUsesTheKitsSequence() throws {
        let drawer = kitRowDrawer()

        try type("D702", intoColumn: "reverseBarcodeID", of: drawer)

        XCTAssertNil(try firstRow(of: drawer).reverseSequence)
        let words = texts(in: drawer)
        XCTAssertTrue(
            words.contains("Updated sample 'D701'. Its 3' sequence was cleared, so the run uses D702's sequence from the kit."),
            "\(words)"
        )
    }

    /// A cell that already holds the new barcode's sequence is right for it, so the change of ID keeps it and says nothing
    /// of a clear.
    func testACellThatAlreadyHoldsTheNewBarcodesSequenceStaysThroughTheIDChange() throws {
        let drawer = kitRowDrawer()
        try type(Self.d702, intoColumn: "forwardSequence", of: drawer)

        try type("D702", intoColumn: "forwardBarcodeID", of: drawer)

        XCTAssertEqual(try firstRow(of: drawer).forwardSequence, Self.d702, "D702's own sequence was cleared when its ID was typed")
        let words = texts(in: drawer)
        XCTAssertTrue(words.contains("Updated sample 'D701'."), "\(words)")
        XCTAssertFalse(words.contains { $0.contains("was cleared") }, "\(words)")
    }

    /// The user effect of the rule for row DEMUX-DRAWER-STALE-SEQUENCE-RUNS-TYPED. An ID emptied and typed again as a kit ID
    /// leaves the cell empty, so Demultiplex… searches the kit's sequence of the new ID and not D701's.
    func testAnIDEmptiedThenAKitIDTypedRunsOnTheKitsSequence() throws {
        let drawer = kitRowDrawer()
        for column in ["forwardBarcodeID", "reverseBarcodeID"] {
            try type("", intoColumn: column, of: drawer)
            try type("D702", intoColumn: column, of: drawer)
        }
        let row = try firstRow(of: drawer)
        XCTAssertNil(row.forwardSequence, "D701's sequence stayed in the 5' cell beside D702")
        XCTAssertNil(row.reverseSequence, "D701's sequence stayed in the 3' cell beside D702")
        let step = DemultiplexStep(
            label: "Plan", barcodeKitID: "truseq-single-a", barcodeLocation: .bothEnds, errorRate: 0.15,
            sampleAssignments: drawer.currentMetadata().sampleAssignments
        )
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "truseq-single-a"))

        let definition = try DemultiplexPlanDefinition(step: step, kit: kit)

        XCTAssertTrue(definition.csvText.contains("D701,\(Self.d702),"), "the run did not search D702's sequence: \(definition.csvText)")
        XCTAssertFalse(definition.csvText.contains(Self.d701), "the run still searches D701's sequence: \(definition.csvText)")
    }
}
