// DemuxDrawerBarcodeIDEditTests.swift - A new Barcode ID in the Demux tab does not keep the old barcode's sequence
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Sweep 2026-11-28 lane L9 (DEMUX-DRAWER-ID-KEEPS-SEQUENCE, S3). Changing a row's 5' or 3' Barcode ID kept that end's
// Sequence cell, so the row showed one barcode's ID beside another's sequence, and Demultiplex… refused in words until
// the person cleared the cell. A changed ID now empties that end's Sequence cell, and the run fills an empty cell from
// the kit by the new ID.

import AppKit
import XCTest
import LungfishIO
import LungfishWorkflow
@testable import LungfishApp

@MainActor
final class DemuxDrawerBarcodeIDEditTests: XCTestCase {
    private static let d701 = "ATTACTCG"
    private static let d702 = "TCCGGAGA"

    /// A Demux tab with one row that holds a barcode and its kit sequence at both ends, the shape Detect's Proceed
    /// writes for a single-index kit.
    private func drawerWithOneRow() -> FASTQMetadataDrawerView {
        let drawer = FASTQMetadataDrawerView()
        drawer.selectDemuxTab()
        drawer.applySampleAssignmentsToCurrentStep([
            FASTQSampleBarcodeAssignment(
                sampleID: "D701", forwardBarcodeID: "D701", forwardSequence: Self.d701,
                reverseBarcodeID: "D701", reverseSequence: Self.d701
            ),
        ])
        return drawer
    }

    /// What the table does when a person ends typing in a cell: it hands the cell's text to its data source.
    private func type(_ text: String, intoColumn id: String, of drawer: FASTQMetadataDrawerView) throws {
        func tables(in view: NSView) -> [NSTableView] {
            ((view as? NSTableView).map { [$0] } ?? []) + view.subviews.flatMap { tables(in: $0) }
        }
        let table = try XCTUnwrap(tables(in: drawer).first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
                                  "the Demux tab has no sample table")
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init(id)), "the Demux table has no \(id) column")
        drawer.tableView(table, setObjectValue: text, for: column, row: 0)
    }

    private func firstRow(of drawer: FASTQMetadataDrawerView) throws -> FASTQSampleBarcodeAssignment {
        try XCTUnwrap(drawer.currentMetadata().sampleAssignments.first, "the drawer holds no sample row")
    }

    func testANew5PrimeBarcodeIDEmptiesThe5PrimeSequenceOnly() throws {
        let drawer = drawerWithOneRow()

        try type("D702", intoColumn: "forwardBarcodeID", of: drawer)

        let row = try firstRow(of: drawer)
        XCTAssertEqual(row.forwardBarcodeID, "D702")
        XCTAssertNil(row.forwardSequence, "the 5' Sequence cell kept \(row.forwardSequence ?? "") beside the new 5' Barcode ID")
        XCTAssertEqual(row.reverseBarcodeID, "D701", "the 3' Barcode ID changed with the 5' one")
        XCTAssertEqual(row.reverseSequence, Self.d701, "the 3' Sequence cell changed with the 5' Barcode ID")
    }

    func testANew3PrimeBarcodeIDEmptiesThe3PrimeSequenceOnly() throws {
        let drawer = drawerWithOneRow()

        try type("D702", intoColumn: "reverseBarcodeID", of: drawer)

        let row = try firstRow(of: drawer)
        XCTAssertEqual(row.reverseBarcodeID, "D702")
        XCTAssertNil(row.reverseSequence, "the 3' Sequence cell kept \(row.reverseSequence ?? "") beside the new 3' Barcode ID")
        XCTAssertEqual(row.forwardBarcodeID, "D701", "the 5' Barcode ID changed with the 3' one")
        XCTAssertEqual(row.forwardSequence, Self.d701, "the 5' Sequence cell changed with the 3' Barcode ID")
    }

    /// An ID cell the person ends editing with the same ID, spaces aside, is no change, so its sequence stays.
    func testTheSameBarcodeIDTypedAgainKeepsTheSequences() throws {
        let drawer = drawerWithOneRow()

        try type(" D701 ", intoColumn: "forwardBarcodeID", of: drawer)
        try type("D701", intoColumn: "reverseBarcodeID", of: drawer)

        let row = try firstRow(of: drawer)
        XCTAssertEqual(row.forwardSequence, Self.d701)
        XCTAssertEqual(row.reverseSequence, Self.d701)
    }

    /// The person's own sequence stays when they type it after the ID, since the ID did not change after it.
    func testASequenceTypedAfterTheNewBarcodeIDStays() throws {
        let drawer = drawerWithOneRow()

        try type("D702", intoColumn: "forwardBarcodeID", of: drawer)
        try type("tccggaga", intoColumn: "forwardSequence", of: drawer)

        XCTAssertEqual(try firstRow(of: drawer).forwardSequence, Self.d702)
    }

    /// DEMUX-DRAWER-ID-CLEAR-ON-TYPE. A person's own sequence, typed first into a row whose ID cell is empty, stays when
    /// they type the ID next: the ID came from an empty cell, not from another barcode.
    func testACustomSequenceTypedBeforeTheFirstBarcodeIDStays() throws {
        let drawer = FASTQMetadataDrawerView()
        drawer.selectDemuxTab()
        drawer.applySampleAssignmentsToCurrentStep([FASTQSampleBarcodeAssignment(sampleID: "S1")])

        try type("acgtacgt", intoColumn: "forwardSequence", of: drawer)
        try type("custom-5", intoColumn: "forwardBarcodeID", of: drawer)
        try type("ggttaacc", intoColumn: "reverseSequence", of: drawer)
        try type("custom-3", intoColumn: "reverseBarcodeID", of: drawer)

        let row = try firstRow(of: drawer)
        XCTAssertEqual(row.forwardBarcodeID, "custom-5")
        XCTAssertEqual(row.forwardSequence, "ACGTACGT", "the 5' sequence typed first was lost when its ID was typed")
        XCTAssertEqual(row.reverseBarcodeID, "custom-3")
        XCTAssertEqual(row.reverseSequence, "GGTTAACC", "the 3' sequence typed first was lost when its ID was typed")
    }

    /// Emptying an ID cell names no other barcode, so the sequence beside it stays.
    func testEmptyingABarcodeIDKeepsItsSequence() throws {
        let drawer = drawerWithOneRow()

        try type("", intoColumn: "forwardBarcodeID", of: drawer)
        try type(" ", intoColumn: "reverseBarcodeID", of: drawer)

        let row = try firstRow(of: drawer)
        XCTAssertNil(row.forwardBarcodeID)
        XCTAssertEqual(row.forwardSequence, Self.d701, "emptying the 5' Barcode ID emptied its sequence")
        XCTAssertNil(row.reverseBarcodeID)
        XCTAssertEqual(row.reverseSequence, Self.d701, "emptying the 3' Barcode ID emptied its sequence")
    }

    /// The user effect. With both ends changed to D702, Demultiplex… no longer refuses with D701's sequence in a D702
    /// row, and the definition it writes holds D702's sequence from the kit.
    func testTheRunAfterAnIDChangeTakesTheNewBarcodesSequenceFromTheKit() throws {
        let drawer = drawerWithOneRow()
        try type("D702", intoColumn: "forwardBarcodeID", of: drawer)
        try type("D702", intoColumn: "reverseBarcodeID", of: drawer)
        let step = DemultiplexStep(
            label: "Plan", barcodeKitID: "truseq-single-a", barcodeLocation: .bothEnds, errorRate: 0.15,
            sampleAssignments: drawer.currentMetadata().sampleAssignments
        )
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "truseq-single-a"))

        let definition = try DemultiplexPlanDefinition(step: step, kit: kit)

        XCTAssertTrue(definition.csvText.contains("D701,\(Self.d702),"), "the run did not search D702's sequence: \(definition.csvText)")
        XCTAssertFalse(definition.csvText.contains(Self.d701), "the run still searches D701's sequence: \(definition.csvText)")
    }

    /// An ID emptied and then typed again keeps the old sequence (the new ID came from an empty cell), so the row holds D702
    /// beside D701's sequence. The run refuses that row in words and names the way out, so no run searches D701's sequence
    /// under D702 without a word (FASTQDemultiplexPlanLaunch.swift typedSequence, review W2-5-UX SF-1).
    func testAnIDEmptiedThenTypedAgainIsRefusedAtTheRunInWords() throws {
        let drawer = drawerWithOneRow()
        try type("", intoColumn: "forwardBarcodeID", of: drawer)
        try type("", intoColumn: "reverseBarcodeID", of: drawer)
        try type("D702", intoColumn: "forwardBarcodeID", of: drawer)
        try type("D702", intoColumn: "reverseBarcodeID", of: drawer)
        let row = try firstRow(of: drawer)
        XCTAssertEqual(row.forwardSequence, Self.d701, "Precondition: the emptied ID kept its sequence")
        XCTAssertEqual(row.reverseSequence, Self.d701, "Precondition: the emptied ID kept its sequence")
        let step = DemultiplexStep(
            label: "Plan", barcodeKitID: "truseq-single-a", barcodeLocation: .bothEnds, errorRate: 0.15,
            sampleAssignments: drawer.currentMetadata().sampleAssignments
        )
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "truseq-single-a"))

        XCTAssertThrowsError(try DemultiplexPlanDefinition(step: step, kit: kit)) { error in
            let words = (error as? DemultiplexPlanRefusal)?.words ?? "\(error)"
            XCTAssertTrue(words.contains("the sequence of D701"), words)
            XCTAssertTrue(words.contains("clear the cell to use D702's sequence"), words)
        }
    }
}
