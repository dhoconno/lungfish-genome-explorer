// MSAViewportInteractionTests.swift - Native alignment selection and layout regressions
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishTestSupport

@MainActor
final class MSAViewportInteractionTests: XCTestCase {
    private var temporaryDirectory: URL!
    // UserDefaults.standard resolves to the app's real bundle identity inside
    // xctest, so tests must never read or write through it. Use a
    // suite-specific instance per test, injected into each controller before
    // its view loads. TestDefaultsSuite removes the suite and its plist when the test ends.
    private var gutterWidthSuite: TestDefaultsSuite!
    private var gutterWidthDefaults: UserDefaults { gutterWidthSuite.defaults }

    override func setUpWithError() throws {
        gutterWidthSuite = makeTestDefaultsSuite(prefix: "MSAViewportInteractionTests")
        temporaryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    private func controller(columns: Int = 6, rowCount: Int = 3) async throws -> MultipleSequenceAlignmentViewController {
        let source = temporaryDirectory.appendingPathComponent("input.fa")
        let sequences = columns == 6 ? ["ACGT-A", "ACCTTA", "AC-TTA"] : Array(repeating: String(repeating: "A", count: columns), count: 3)
        let names = (0..<rowCount).map { $0 < 3 ? ["first", "middle", "last"][$0] : "synthetic-\($0)" }
        let fasta = zip(names, (0..<rowCount).map { sequences[$0 % sequences.count] }).map { ">\($0)\n\($1)\n" }.joined()
        try fasta.write(to: source, atomically: true, encoding: .utf8)
        let bundle = temporaryDirectory.appendingPathComponent("test.lungfishmsa")
        _ = try MultipleSequenceAlignmentBundle.importAlignment(from: source, to: bundle)
        let controller = MultipleSequenceAlignmentViewController()
        controller.gutterWidthDefaults = gutterWidthDefaults
        controller.view.frame = NSRect(x: 0, y: 0, width: 600, height: 600)
        try await controller.displayBundle(at: bundle)
        controller.view.layoutSubtreeIfNeeded()
        return controller
    }

    private func descendant(_ root: NSView, _ identifier: String) throws -> NSView {
        if root.accessibilityIdentifier() == identifier { return root }
        for child in root.subviews {
            if let found = try? descendant(child, identifier) { return found }
        }
        throw NSError(domain: "Missing view \(identifier)", code: 1)
    }

    private func event(in view: NSView, x: CGFloat, row: Int, modifiers: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .leftMouseDown) throws -> NSEvent {
        let point = view.convert(NSPoint(x: x, y: CGFloat(row) * 24 + 10), to: nil)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    /// Sends one synthetic pixel wheel event to `surface`, then waits until
    /// `condition` holds.
    ///
    /// NSScrollView coalesces continuous wheel deltas and, under load, holds a
    /// delta until the next scroll event arrives instead of applying it on the
    /// following run-loop turn. Real input keeps events flowing; a test that
    /// sends a single event does not, so the last surface in a sequence was
    /// never flushed (reproduced: 12 concurrent processes under CPU load held
    /// about 70 of 300 events, each applied only when the next event came).
    /// While waiting, zero-delta events are sent to release a held delta. They
    /// cannot scroll anything themselves, so `condition` still holds only if
    /// the real event, delivered through `surface`, moved the view.
    private func sendWheel(
        to surface: NSView,
        wheelCount: UInt32 = 2,
        vertical: Int32,
        horizontal: Int32 = 0,
        timeout: TimeInterval = 20,
        until condition: () -> Bool
    ) async throws {
        let event = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: wheelCount,
            wheel1: vertical, wheel2: horizontal, wheel3: 0
        ))
        surface.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        let deadline = Date().addingTimeInterval(timeout)
        var nextFlush = Date().addingTimeInterval(0.1)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
            if !condition(), Date() >= nextFlush {
                let flush = try XCTUnwrap(CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                    wheel1: 0, wheel2: 0, wheel3: 0
                ))
                surface.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: flush)))
                nextFlush = Date().addingTimeInterval(0.1)
            }
        }
    }

    func testUseConsensusRestoresBaselineWithoutChangingAlignmentOrSelection() async throws {
        let controller = try await controller()
        let before = controller.bundle?.manifest.referenceRowID
        let gutter = try descendant(controller.view, "multiple-sequence-alignment-row-gutter")
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 0))
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 2, modifiers: [.command]))
        let selectedBefore = controller.testingSelectedFASTARecords
        let menu = try XCTUnwrap(gutter.menu(for: try event(in: gutter, x: 70, row: 2, type: .rightMouseDown)))
        let reference = try XCTUnwrap(menu.items.first { $0.title == "Use as Reference" })
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(reference.action), to: reference.target, from: reference))
        let reset = try XCTUnwrap(menu.items.first { $0.title == "Use Consensus" })
        XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(reset.action), to: reset.target, from: reset))
        controller.applyReferenceRowID(nil)
        XCTAssertNil(controller.testingReferenceRowName)
        XCTAssertEqual(controller.testingSelectedFASTARecords, selectedBefore)
        XCTAssertTrue(controller.testingAlignmentMatrixPreview(rowCount: 1, columnCount: 1).first?.hasSuffix(".") == true)
        XCTAssertEqual(controller.bundle?.manifest.referenceRowID, before)
    }

    func testPinnedComparisonGeometryAndLiteralTargetSurviveVerticalScroll() async throws {
        let controller = try await controller(rowCount: 90)
        let pinned = try descendant(controller.view, "msaComparisonHeader")
        let gutter = try descendant(controller.view, "multiple-sequence-alignment-row-gutter")
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        let scroll = try XCTUnwrap(matrix.enclosingScrollView)
        XCTAssertEqual(pinned.frame.height, 26, accuracy: 0.01)
        XCTAssertEqual(matrix.frame.height, 90 * 24, accuracy: 0.01)
        let frame = pinned.convert(pinned.bounds, to: controller.view)
        XCTAssertEqual(frame.minY, scroll.convert(scroll.bounds, to: controller.view).maxY, accuracy: 0.01)
        matrix.mouseDown(with: try event(in: matrix, x: 4, row: 0))
        XCTAssertEqual(controller.testingSelectedRowName, "first")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 125))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertEqual(pinned.convert(pinned.bounds, to: controller.view), frame)
        XCTAssertEqual(gutter.convert(gutter.bounds, to: controller.view).minY, matrix.enclosingScrollView!.convert(scroll.bounds, to: controller.view).minY, accuracy: 0.01)
        XCTAssertEqual(pinned.accessibilityValue() as? String, controller.testingConsensusDisplayPreview)
        controller.testingSelectReferenceRow(named: "last")
        controller.applyResidueIdentityDisplayMode(.dotsToReference)
        XCTAssertEqual(pinned.accessibilityValue() as? String, "AC-TTA")
        XCTAssertEqual(pinned.accessibilityLabel(), "Reference · last")
        XCTAssertEqual(pinned.convert(pinned.bounds, to: controller.view), frame)
        controller.applyResidueIdentityDisplayMode(.letters)
        XCTAssertEqual(pinned.accessibilityValue() as? String, controller.testingConsensusDisplayPreview)
    }

    func testWheelScrollsEveryRowSurfaceAndSynchronizesHorizontalComparison() async throws {
        // Under the gate's one-process-per-test parallel mode, this test can be the
        // first (and only) AppKit activity in its process. NSApplication.shared is
        // lazily bootstrapped by AppKit, and a synthetic scrollWheel event dispatched
        // before that bootstrap has settled is silently dropped by NSScrollView --
        // observed as a deterministic failure in isolation that does not reproduce
        // when this test runs after any other AppKit-touching test in the same
        // process. Force the same warm state explicitly instead of depending on
        // another test's side effect.
        _ = NSApplication.shared
        let controller = try await controller(columns: 100, rowCount: 90)
        controller.resetZoom()
        let selectedBefore = controller.testingSelectedFASTARecords
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        let gutter = try descendant(controller.view, "multiple-sequence-alignment-row-gutter")
        let scroll = try XCTUnwrap(matrix.enclosingScrollView)
        let window = NSWindow(contentRect: controller.view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = controller.view
        defer { window.contentView = nil }
        window.layoutIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 50_000_000)
        // Control target establishes that the synthetic event drives native AppKit scrolling.
        for surface in [scroll as NSView, gutter, matrix, controller.testingGutterResizeHandle,
                        try descendant(controller.view, "msaComparisonLabel"),
                        try descendant(controller.view, "msaComparisonHeader")] {
            scroll.contentView.scroll(to: .zero)
            try await sendWheel(to: surface, vertical: -80) { scroll.contentView.bounds.minY != 0 }
            XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0, "Wheel over \(surface.accessibilityIdentifier() ?? "surface") must scroll")
        }
        XCTAssertGreaterThanOrEqual(matrix.frame.width, scroll.contentView.bounds.width)
        // Native predominant-axis scrolling intentionally ignores X on vertical gestures.
        try await sendWheel(to: gutter, vertical: 0, horizontal: -80) { scroll.contentView.bounds.minX != 0 }
        XCTAssertGreaterThan(scroll.contentView.bounds.minX, 0)
        let pinned = try descendant(controller.view, "msaComparisonHeader")
        XCTAssertEqual(pinned.bounds.minX, scroll.contentView.bounds.minX, accuracy: 0.01)
        XCTAssertEqual(controller.testingSelectedFASTARecords, selectedBefore)
    }

    func testWheelOverTrailingBlankRowWidthUsesTheNativeMatrixScrollPath() async throws {
        // See the comment in testWheelScrollsEveryRowSurfaceAndSynchronizesHorizontal
        // Comparison: a synthetic scrollWheel dispatched before NSApplication.shared
        // has been touched anywhere in this process is silently dropped.
        _ = NSApplication.shared
        let controller = try await controller(rowCount: 90)
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        let scroll = try XCTUnwrap(matrix.enclosingScrollView)
        let window = NSWindow(contentRect: controller.view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = controller.view
        defer { window.contentView = nil }
        window.layoutIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: 50_000_000)
        let blankX = matrix.bounds.maxX - 16
        XCTAssertGreaterThan(blankX, controller.testingAlignmentColumnWidth * 6)
        let hit = try XCTUnwrap(matrix.hitTest(matrix.convert(NSPoint(x: blankX, y: 12), to: matrix.superview)))
        XCTAssertTrue(hit === matrix)
        try await sendWheel(to: hit, wheelCount: 1, vertical: -80) { scroll.contentView.bounds.minY != 0 }
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 0)
    }

    func testFirstRowAnnotationAndCellOverlaysStartAtBodyOrigin() async throws {
        let controller = try await controller()
        controller.testingSelectBlock(rowRange: 0...0, displayedColumnRange: 0...2)
        try controller.testingAddAnnotationFromSelection(name: "Synthetic feature", type: "gene")
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        let cell = try XCTUnwrap(matrix.subviews.first { $0.accessibilityRole() == .cell })
        XCTAssertEqual(cell.frame.minY, 0, accuracy: 0.01)
        let track = try XCTUnwrap(matrix.subviews.first { $0.accessibilityLabel()?.contains("Synthetic feature") == true })
        XCTAssertGreaterThanOrEqual(track.frame.minY, 0)
        XCTAssertLessThan(track.frame.midY, 24)
        let point = matrix.convert(NSPoint(x: track.frame.midX, y: track.frame.midY), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        XCTAssertTrue(matrix.menu(for: click)?.items.contains { $0.title == "Zoom to Annotation" } == true)
        matrix.mouseDown(with: try event(in: matrix, x: 4, row: 2))
        XCTAssertEqual(controller.testingSelectedRowName, "last")
        let lastCell = try XCTUnwrap(matrix.subviews.first { $0.accessibilityRole() == .cell })
        XCTAssertEqual(lastCell.frame.minY, 48, accuracy: 0.01)
    }

    func testFitTracksFinalViewportAndResizeWhileManualZoomStaysFixed() async throws {
        let controller = try await controller(columns: 1000)
        controller.view.frame.size.width = 1500
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.testingAlignmentColumnWidth * 1000, controller.testingEffectiveVisibleMatrixWidth - 8, accuracy: 1)
        controller.zoomIn()
        let manualWidth = controller.testingAlignmentColumnWidth
        controller.view.frame.size.width = 1800
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.testingAlignmentColumnWidth, manualWidth, accuracy: 0.001)
        controller.zoomToFit()
        controller.view.frame.size.width = 1200
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.testingAlignmentColumnWidth * 1000, controller.testingEffectiveVisibleMatrixWidth - 8, accuracy: 1)
    }

    func testShortAlignmentDocumentFillsWideViewportWithoutFixedMinimumOverflow() async throws {
        let controller = try await controller()
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        XCTAssertEqual(matrix.frame.width, controller.testingEffectiveVisibleMatrixWidth, accuracy: 1)
        controller.view.frame.size.width = 1800
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(matrix.frame.width, controller.testingEffectiveVisibleMatrixWidth, accuracy: 1)
    }

    func testGutterCommandSelectionExportsOnlyExactWholeRows() async throws {
        let controller = try await controller()
        let gutter = try descendant(controller.view, "multiple-sequence-alignment-row-gutter")
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 0))
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 2, modifiers: [.command]))
        XCTAssertEqual(controller.testingSelectedFASTARecords, [">first\nACGTA\n", ">last\nACTTA\n"])
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 0, modifiers: [.command]))
        XCTAssertEqual(controller.testingSelectedRowName, "last")
    }

    func testBlankRowClickAndShiftClickSelectWholeRows() async throws {
        let controller = try await controller()
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        matrix.mouseDown(with: try event(in: matrix, x: 250, row: 0))
        matrix.mouseDown(with: try event(in: matrix, x: 250, row: 2, modifiers: [.shift]))
        XCTAssertEqual(controller.testingSelectedFASTARecords.count, 3)
        XCTAssertEqual(controller.testingSelectedFASTARecords.last, ">last\nACTTA\n")
    }

    func testReferenceRowRemainsReadableInDotsMode() async throws {
        let controller = try await controller()
        controller.applyResidueIdentityDisplayMode(.dotsToReference)
        XCTAssertEqual(controller.testingAlignmentMatrixPreview(rowCount: 1, columnCount: 6), ["first ACGT-A"])
    }
    func testAlignmentDoesNotShowGenericAnnotationTabs() async throws {
        let controller = try await controller()
        let drawer = try descendant(controller.view, "annotation-table-drawer")
        XCTAssertTrue(drawer.isHidden || drawer.frame.height == 0)
    }

    func testSelectedCellDoesNotInterceptMatrixDragStart() async throws {
        let controller = try await controller()
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        let hit = matrix.hitTest(NSPoint(x: 4, y: 36))
        XCTAssertTrue(hit === matrix)
    }

    private func copyKey() throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0, windowNumber: 0, context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
    }

    func testCopyUsesExactNoncontiguousRowsAndPreservesSelectionOnContextClick() async throws {
        let controller = try await controller()
        let gutter = try descendant(controller.view, "multiple-sequence-alignment-row-gutter")
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        var request: MultipleSequenceAlignmentExportRequest?
        controller.onCopyMSASelectionRequested = { request = $0 }
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 0))
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 2, modifiers: [.command]))
        _ = matrix.menu(for: try event(in: matrix, x: 10, row: 0, type: .rightMouseDown))
        matrix.keyDown(with: try copyKey())
        let rows = try XCTUnwrap(controller.bundle?.rows)
        XCTAssertEqual(request?.rows, [rows[0].id, rows[2].id].joined(separator: ","))
        XCTAssertNil(request?.columns)
        XCTAssertEqual(request?.selectedRowCount, 2)
    }

    func testSingleCellCopyKeepsTheExactColumn() async throws {
        let controller = try await controller()
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        var request: MultipleSequenceAlignmentExportRequest?
        controller.onCopyMSASelectionRequested = { request = $0 }
        controller.testingSelect(row: 0, displayedColumn: 4)
        matrix.keyDown(with: try copyKey())
        XCTAssertEqual(request?.columns, "5-5")
        XCTAssertEqual(request?.selectedRowCount, 1)
    }

    func testResidueDragCopiesSelectedColumnsIncludingGaps() async throws {
        let controller = try await controller()
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        var request: MultipleSequenceAlignmentExportRequest?
        controller.onCopyMSASelectionRequested = { request = $0 }
        matrix.mouseDown(with: try event(in: matrix, x: 13, row: 0))
        matrix.mouseDragged(with: try event(in: matrix, x: 49, row: 2, type: .leftMouseDragged))
        matrix.mouseUp(with: try event(in: matrix, x: 49, row: 2, type: .leftMouseUp))
        matrix.keyDown(with: try copyKey())
        XCTAssertEqual(request?.columns, "2-5")
        XCTAssertEqual(request?.selectedRowCount, 3)
    }

    func testContextReferenceChangesComparisonAndNotSelectionMembership() async throws {
        let controller = try await controller()
        let gutter = try descendant(controller.view, "multiple-sequence-alignment-row-gutter")
        var changedReference: String?
        controller.onReferenceRowChanged = { changedReference = $0 }
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 0))
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 2, modifiers: [.command]))
        let menu = try XCTUnwrap(gutter.menu(for: try event(in: gutter, x: 70, row: 2, type: .rightMouseDown)))
        let item = try XCTUnwrap(menu.items.first { $0.title == "Use as Reference" })
        let action = try XCTUnwrap(item.action)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: item.target, from: item))
        XCTAssertEqual(changedReference, controller.bundle?.rows[2].id)
        XCTAssertEqual(controller.testingSelectedRowName, "2 rows")
        XCTAssertEqual(controller.testingReferenceRowName, "last")
        XCTAssertEqual(controller.testingAlignmentMatrixPreview(rowCount: 3, columnCount: 6).last, "last AC-TTA")
    }

    func testNativeCopyAndSelectAllResponderActionsKeepSelectionScope() async throws {
        let controller = try await controller()
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        var request: MultipleSequenceAlignmentExportRequest?
        controller.onCopyMSASelectionRequested = { request = $0 }
        XCTAssertTrue(matrix.tryToPerform(NSSelectorFromString("selectAll:"), with: nil))
        XCTAssertTrue(matrix.tryToPerform(NSSelectorFromString("copy:"), with: nil))
        XCTAssertEqual(request?.selectedRowCount, 3)
        XCTAssertNil(request?.columns)
    }

    func testExportAlignmentKeepsExactNoncontiguousRowsAndCellRange() async throws {
        let controller = try await controller()
        let gutter = try descendant(controller.view, "multiple-sequence-alignment-row-gutter")
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        var request: MultipleSequenceAlignmentExportRequest?
        controller.onExportAlignmentRequested = { request = $0 }
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 0))
        gutter.mouseDown(with: try event(in: gutter, x: 70, row: 2, modifiers: [.command]))
        let menu = try XCTUnwrap(gutter.menu(for: try event(in: gutter, x: 70, row: 2, type: .rightMouseDown)))
        let export = try XCTUnwrap(menu.items.first { $0.title == "Export Alignment…" })
        let action = try XCTUnwrap(export.action)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: export.target, from: export))
        let rows = try XCTUnwrap(controller.bundle?.rows)
        XCTAssertEqual(request?.rows, [rows[0].id, rows[2].id].joined(separator: ","))
        XCTAssertNil(request?.columns)
        controller.testingSelectBlock(rowRange: 0...2, displayedColumnRange: 1...4)
        let blockMenu = try XCTUnwrap(matrix.menu(for: try event(in: matrix, x: 13, row: 2, type: .rightMouseDown)))
        let blockExport = try XCTUnwrap(blockMenu.items.first { $0.title == "Export Alignment…" })
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: blockExport.target, from: blockExport))
        XCTAssertEqual(request?.columns, "2-5")
        XCTAssertEqual(request?.selectedRowCount, 3)
    }

    /// The cell an alignment selects when it opens is where the cursor starts, not a choice, so Export Alignment
    /// asks for the whole alignment until the person selects more than one cell (MSA-EXPORT-DEFAULTS-TO-ONE-ROW).
    func testExportAlignmentOnAFreshlyOpenedAlignmentAsksForTheWholeAlignment() async throws {
        let controller = try await controller()
        var request: MultipleSequenceAlignmentExportRequest?
        controller.onExportAlignmentRequested = { request = $0 }
        let export = try XCTUnwrap(controller.selectionContextMenu().items.first { $0.title == "Export Alignment…" })
        let action = try XCTUnwrap(export.action)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: export.target, from: export))
        XCTAssertNil(request?.rows, "the open's own first cell chooses no rows")
        XCTAssertNil(request?.columns, "the open's own first cell chooses no columns")
        XCTAssertEqual(request?.selectedRowCount, 0)
        XCTAssertEqual(request?.totalRowCount, 3)
        controller.testingSelect(row: 1, displayedColumn: 2)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: export.target, from: export))
        XCTAssertNil(request?.rows, "one residue the person clicks is where the cursor sits, not a subalignment")
        XCTAssertNil(request?.columns)
        XCTAssertEqual(request?.selectedRowCount, 0)
        controller.testingSelectBlock(rowRange: 1...1, displayedColumnRange: 2...3)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: export.target, from: export))
        let rows = try XCTUnwrap(controller.bundle?.rows)
        XCTAssertEqual(request?.rows, rows[1].id, "a block the person selects still exports as chosen")
        XCTAssertEqual(request?.columns, "3-4")
        XCTAssertEqual(request?.selectedRowCount, 1)
    }

    /// A block the person selects in the first row still exports as chosen. Only a single residue asks for the whole alignment.
    func testExportAlignmentKeepsABlockSelectedInTheFirstRow() async throws {
        let controller = try await controller()
        var request: MultipleSequenceAlignmentExportRequest?
        controller.onExportAlignmentRequested = { request = $0 }
        let export = try XCTUnwrap(controller.selectionContextMenu().items.first { $0.title == "Export Alignment…" })
        let action = try XCTUnwrap(export.action)
        let rows = try XCTUnwrap(controller.bundle?.rows)
        controller.testingSelectBlock(rowRange: 0...0, displayedColumnRange: 0...1)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: export.target, from: export))
        XCTAssertEqual(request?.rows, rows[0].id, "two cells in the first row are a choice")
        XCTAssertEqual(request?.columns, "1-2")
        XCTAssertEqual(request?.selectedRowCount, 1)
        controller.testingSelectBlock(rowRange: 0...0, displayedColumnRange: 1...2)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: export.target, from: export))
        XCTAssertEqual(request?.rows, rows[0].id)
        XCTAssertEqual(request?.columns, "2-3")
        XCTAssertEqual(request?.selectedRowCount, 1)
    }

    /// A right-click on the first row's name chooses that row, as it does for any other row. The cell the alignment
    /// selects when it opens is only where the cursor starts, so Export Alignment gives the clicked row and not the
    /// whole alignment (MSA-EXPORT-FIRST-ROW-NAME-RIGHT-CLICK).
    func testRightClickingTheFirstRowsNameExportsThatRow() async throws {
        let controller = try await controller()
        let gutter = try descendant(controller.view, "multiple-sequence-alignment-row-gutter")
        var request: MultipleSequenceAlignmentExportRequest?
        controller.onExportAlignmentRequested = { request = $0 }
        let menu = try XCTUnwrap(gutter.menu(for: try event(in: gutter, x: 70, row: 0, type: .rightMouseDown)))
        let export = try XCTUnwrap(menu.items.first { $0.title == "Export Alignment…" })
        let action = try XCTUnwrap(export.action)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: export.target, from: export))
        let rows = try XCTUnwrap(controller.bundle?.rows)
        XCTAssertEqual(request?.rows, rows[0].id, "the clicked first row exports, as the name of any other row does")
        XCTAssertEqual(request?.selectedRowCount, 1)
    }

    func testAnnotationAccessibilityOverlayDoesNotSwallowModifiedRowClicks() async throws {
        let controller = try await controller()
        try controller.testingAddAnnotationFromSelection(name: "feature", type: "gene")
        let matrix = try descendant(controller.view, "multiple-sequence-alignment-matrix-view")
        XCTAssertTrue(matrix.hitTest(NSPoint(x: 4, y: 44)) === matrix)
        matrix.mouseDown(with: try event(in: matrix, x: 4, row: 2, modifiers: [.command]))
        XCTAssertEqual(controller.testingSelectedRowName, "2 rows")
    }

    func testGutterResizeRefitsAlignment() async throws {
        let controller = try await controller(columns: 1000)
        controller.view.frame.size.width = 1500
        controller.view.layoutSubtreeIfNeeded()
        controller.testingSetGutterWidth(400)
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.testingAlignmentColumnWidth * 1000, controller.testingEffectiveVisibleMatrixWidth - 8, accuracy: 1)
    }

    func testBuildTreeIsAvailableWithAnySelectionOnceABundleIsLoaded() async throws {
        let controller = try await controller()
        XCTAssertTrue(controller.testingBuildTreeContextItemEnabled)
        var requests: [MultipleSequenceAlignmentTreeInferenceRequest] = []
        controller.onInferTreeRequested = { requests.append($0) }
        controller.testingSelectBlock(rowRange: 0...0, displayedColumnRange: 1...2)
        XCTAssertTrue(controller.testingBuildTreeContextItemEnabled, "one row, the dialog validates scope")
        controller.testingInferTreeFromAlignment()
        XCTAssertEqual(requests.count, 1, "the two-row guard is gone")
        XCTAssertEqual(requests.first?.rows?.split(separator: ",").count, 1)
    }

    func testMatrixAndGutterOfferBuildTreeAccessibilityActionWhileABundleIsLoaded() async throws {
        let controller = try await controller()
        let names = controller.testingTreeAccessibilityActionNames
        XCTAssertEqual(names.matrix, ["Build Tree with IQ-TREE\u{2026}"])
        XCTAssertEqual(names.gutter, ["Build Tree with IQ-TREE\u{2026}"])

        var requested = 0
        controller.onInferTreeRequested = { _ in requested += 1 }
        XCTAssertTrue(controller.testingPerformMatrixTreeAccessibilityAction())
        XCTAssertEqual(requested, 1)
    }

}
