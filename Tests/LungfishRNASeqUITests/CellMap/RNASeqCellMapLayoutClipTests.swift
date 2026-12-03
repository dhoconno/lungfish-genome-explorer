// RNASeqCellMapLayoutClipTests.swift - The cell map's clips, as frames (X9-5, CELLMAP-LAYOUT-CLIPS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Walk B1 and B2 of 2026.11.15. The selection line was cut at the inspector's edge, and the focus ring of a clicked legend
// row ran through the last digit of its count. The selection line has since lost its how-to words to "About selecting"
// (5.6 S1b) and wraps, so its frames are pinned here. The ring is the legend's 2 pt border on the row, so the row's
// swatch and count must lie inside it. The parent fact keeps its file name, and the Point size unit has the room it needs.

import AppKit
@testable import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

@MainActor
final class RNASeqCellMapLayoutClipTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "x9-5-clips") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func open() async throws -> (RNASeqResultSurface, RNASeqCellMapViewController) {
        let (_, map) = try RNASeqCellMapViewFixtures.cellMap(in: root)
        let surface = RNASeqResultSurface()
        let outcome = RNASeqResultSurface.read(map)
        guard case .loaded(let result) = outcome else {
            XCTFail("the cell map does not read: \(outcome)")
            throw CocoaError(.fileReadCorruptFile)
        }
        surface.present(outcome, bundleURL: map, cellMap: await RNASeqCellMapLoader.load(result: result, bundleURL: map))
        let controller = try XCTUnwrap(surface.controller.cellMap)
        surface.controller.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        surface.controller.view.layoutSubtreeIfNeeded()
        return (surface, controller)
    }

    /// B2. The ring round the focused row is the row layer's border, and the swatch and the count lie inside it.
    func testTheFocusRingOfALegendRowLeavesRoomRoundTheSwatchAndTheCount() async throws {
        let (surface, controller) = try await open()
        defer { withExtendedLifetime(surface) {} }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = surface.controller.view
        window.layoutIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(controller.legendView))
        controller.legendView.moveFocus(by: 0)
        let row = try XCTUnwrap(controller.legendView.rowViews.first as? NSStackView)
        let ring = try XCTUnwrap(row.layer?.borderWidth)
        XCTAssertEqual(ring, 2, "the focused row has a ring")
        let swatch = try XCTUnwrap(row.arrangedSubviews.first), count = try XCTUnwrap(row.arrangedSubviews.last)
        XCTAssertGreaterThanOrEqual(swatch.frame.minX, ring, "the ring runs through the swatch: swatch \(swatch.frame) in row \(row.bounds)")
        XCTAssertLessThanOrEqual(count.frame.maxX, row.bounds.maxX - ring, "the ring runs through the last digit of the count: count \(count.frame) in row \(row.bounds)")
        XCTAssertGreaterThanOrEqual(count.frame.minY, ring, "the ring runs through the count's top: count \(count.frame) in row \(row.bounds)")
        XCTAssertLessThanOrEqual(count.frame.maxY, row.bounds.maxY - ring, "the ring runs through the count's bottom: count \(count.frame) in row \(row.bounds)")
    }

    /// B1. The selection line and the note under it end inside the column and are not cut short, with nothing selected and
    /// with a joined selection, whose note wraps.
    func testTheSelectionLineAndItsNoteStayInsideTheColumn() async throws {
        let (surface, controller) = try await open()
        defer { withExtendedLifetime(surface) {} }
        let column = try XCTUnwrap(controller.selectionField.superview?.superview as? NSStackView)
        let limit = column.bounds.width - RNASeqCellMapViewController.columnInsets.right
        func assertWhole(_ field: NSTextField, _ state: String) {
            let frame = field.convert(field.bounds, to: column)
            XCTAssertGreaterThan(frame.width, 0, "\(state): the line has no width")
            XCTAssertLessThanOrEqual(frame.maxX, limit + 0.5, "\(state): the line runs past the column: \(frame), limit \(limit)")
            XCTAssertLessThanOrEqual(field.intrinsicContentSize.height, field.frame.height + 1, "\(state): the line is cut short: \(field.stringValue)")
        }
        XCTAssertEqual(controller.selectionField.stringValue, RNASeqEmbeddingSelectionWords.none)
        XCTAssertFalse(controller.selectionField.stringValue.contains("legend"), "the how-to words sit in About selecting")
        assertWhole(controller.selectionField, "nothing selected")

        controller.selectLegendRow(0, adding: false)
        await controller.selectionWork?.value
        controller.selectPolygon([.init(x: -1000, y: -1000), .init(x: 1000, y: -1000), .init(x: 1000, y: 1000)], mode: .add)
        await controller.selectionWork?.value
        column.layoutSubtreeIfNeeded()
        XCTAssertFalse(controller.selectionNote.isHidden, "a joined selection shows its note")
        assertWhole(controller.selectionField, "joined selection")
        assertWhole(controller.selectionNote, "joined selection's note")
    }

    /// F2 and B1. The fact keeps its file name: `factLines` holds the parent's name and its path, which the Inspector shows.
    func testTheParentResultFactKeepsItsFileName() async throws {
        let (surface, controller) = try await open()
        defer { withExtendedLifetime(surface) {} }
        let shown = try XCTUnwrap(controller.snapshot)
        let path = try XCTUnwrap(controller.result?.manifest.parent?.path)
        XCTAssertTrue(path.hasSuffix(".lungfishrnaseq"), path)
        XCTAssertEqual(controller.factLines(shown).first { $0.label == "Parent result" }?.value, "pbmc (\(path))")
    }

    /// The Point size row gives the slider, the number field and the unit the width they need, so "pt" never reads "p".
    func testThePointSizeControlHasTheRoomItNeeds() async throws {
        let (surface, controller) = try await open()
        defer { withExtendedLifetime(surface) {} }
        let host = controller.pointSizeHost
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.frame.width, 0)
        XCTAssertLessThanOrEqual(host.fittingSize.width, host.frame.width + 0.5,
                                 "the row gives the control \(host.frame.width) pt and it needs \(host.fittingSize.width)")
    }
}
