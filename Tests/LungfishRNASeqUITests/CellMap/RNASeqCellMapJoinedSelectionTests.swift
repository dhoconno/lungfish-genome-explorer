// RNASeqCellMapJoinedSelectionTests.swift - A joined selection says why two items are off, and a gutter press lassos (X9-5, CELLMAP-SELECT-JOINED)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// `rnaseq cell-map select` takes one polygon or the labels of one set, so a selection joined from two lassos, a lasso with
// a label, or a pick by samples highlights and counts but names no one command (5.5 CM-SELECT-APP finding 2). The two
// buttons already give the reason in their help tag (S2h). The plot's context menu, where the same two items sit, gives
// it too. A press in the gutter left of the plot, where cells touch the plot's edge, starts the lasso (SWIFT's F3 ruling,
// the unit twin: the root's hit test 10 pt left of the plot returns the plot).

import AppKit
@testable import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishRNASeqUI

@MainActor
final class RNASeqCellMapJoinedSelectionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "x9-5-joined") }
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
        controller.requestRaster()
        await settle(controller)
        return (surface, controller)
    }

    private func settle(_ controller: RNASeqCellMapViewController) async {
        await controller.selectionWork?.value
        while let work = controller.work {
            await work.value
            if controller.work == work { return }
        }
    }

    func testTheMenuItemsThatAreOffForAJoinedSelectionGiveTheReasonInTheirHelpTag() async throws {
        let (surface, controller) = try await open()
        defer { withExtendedLifetime(surface) {} }
        func items() -> [NSMenuItem] { Array(controller.selectionMenu().items.prefix(2)) }
        XCTAssertEqual(items().map(\.title), [RNASeqEmbeddingSelectionWords.saveTitle, RNASeqEmbeddingSelectionWords.pseudobulkTitle])
        XCTAssertEqual(items().map(\.toolTip), [nil, nil], "with nothing selected the items give no reason")

        controller.selectLegendRow(0, adding: false)
        await settle(controller)
        XCTAssertEqual(items().map(\.isEnabled), [true, true], "one set's labels name the selection")
        XCTAssertEqual(items().map(\.toolTip), [nil, nil], "nothing is off, so no reason")

        controller.selectPolygon([.init(x: -1000, y: -1000), .init(x: 1000, y: -1000), .init(x: 1000, y: 1000)], mode: .add)
        await settle(controller)
        XCTAssertNil(controller.selectionRequest(), "a joined selection has no one command")
        XCTAssertEqual(items().map(\.isEnabled), [false, false])
        XCTAssertEqual(items().map(\.toolTip), [RNASeqEmbeddingSelectionWords.noOneCommandHelp, RNASeqEmbeddingSelectionWords.noOneCommandHelp],
                       "the two items say why they are off")
        XCTAssertEqual([controller.saveSelectionButton.toolTip, controller.pseudobulkSelectionButton.toolTip],
                       [RNASeqEmbeddingSelectionWords.noOneCommandHelp, RNASeqEmbeddingSelectionWords.noOneCommandHelp],
                       "the buttons already do")
    }

    func testAPressInTheGutterLeftOfThePlotStartsALasso() async throws {
        let (surface, controller) = try await open()
        defer { withExtendedLifetime(surface) {} }
        let plot = controller.plot, view = controller.view
        XCTAssertGreaterThan(plot.frame.minX, 20, "the cell map leaves a gutter left of the plot")
        // 10 pt left of the plot and well above the rotated y axis label, which sits at the gutter's middle.
        let press = NSPoint(x: -10, y: plot.bounds.height - 30)
        let hit = view.hitTest(view.convert(plot.convert(press, to: view), to: view.superview))
        XCTAssertTrue(hit === plot, "a press 10 pt left of the plot reaches the plot, and it reached \(String(describing: hit))")

        let width = plot.bounds.width, height = plot.bounds.height
        let drag = [NSPoint(x: -10, y: -10), NSPoint(x: width + 10, y: -10), NSPoint(x: width + 10, y: height + 10), NSPoint(x: -10, y: height + 10)]
        func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: plot.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // AppKit sends the press, the drag and the release to the view the press reached.
        let target = try XCTUnwrap(hit)
        target.mouseDown(with: try event(.leftMouseDown, press))
        for point in drag { target.mouseDragged(with: try event(.leftMouseDragged, point)) }
        target.mouseUp(with: try event(.leftMouseUp, drag[drag.count - 1]))
        await settle(controller)
        XCTAssertEqual(controller.selection?.count, 197, "a lasso begun in the gutter round every drawn cell of UMAP selects them")
    }
}
