// ViewportHostLineOnOtherSurfacesTests.swift - The host's line on MHC, NVD, CZ ID and the tree, in a window with a toolbar (VS-HOST-LINE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import SwiftUI
import XCTest
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp
@testable import LungfishKit
@testable import LungfishNvdUI
@testable import LungfishPhylogeneticsUI
@testable import LungfishTaxonomyUI

/// A toolbar with one item, so that the window's content layout starts below a toolbar as in the main window.
@MainActor
private final class HostLineToolbar: NSObject, NSToolbarDelegate {
    static let item = NSToolbarItem.Identifier("view-memory-other-surfaces-line-item")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.item] }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.item] }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Item"
        item.view = NSButton(title: "Item", target: nil, action: nil)
        return item
    }
}

/// HOST-LINE-NVD-CZID-TREE-NO-DRAW-TEST and MHC-LINE-UNTESTED-SAFE-AREA-BAND. Kraken2 has a draw case of its own
/// (`ViewportHostLineOnKraken2Tests`). NVD, CZ ID, the tree and MHC keep the default `pinsTopToSafeArea == false`, so
/// each is pinned to the viewer's edge and clears the title bar and toolbar with its own first row or, for MHC, with
/// its safe-area inset. These cases run in a window that draws its content under a toolbar, as the main window does,
/// and draw the line through `showResetLine`, the one call every line of the host goes through, since only the layout
/// is in question here.
@MainActor
final class ViewportHostLineOnOtherSurfacesTests: XCTestCase {
    private var window: NSWindow!
    private var toolbarDelegate: HostLineToolbar!
    private var folder: URL?

    override func tearDown() async throws {
        window?.close()
        window = nil
        toolbarDelegate = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    /// A viewer in a window with `.fullSizeContentView` and a one-item toolbar, as the main window.
    private func makeViewer() -> ViewerViewController {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let delegate = HostLineToolbar()
        let toolbar = NSToolbar(identifier: "view-memory-other-surfaces-line-toolbar")
        toolbar.delegate = delegate
        window.toolbar = toolbar
        self.window = window
        toolbarDelegate = delegate
        let viewer = ViewerViewController()
        window.contentView = viewer.view
        return viewer
    }

    /// Lays the window out until its safe-area insets have reached every view, as the run loop's display cycles do.
    /// A surface two or three views deep takes a pass for each level before its safe-area guide follows a move.
    private func layOut(_ viewer: ViewerViewController) {
        for _ in 0..<6 {
            window.layoutIfNeeded()
            viewer.view.layoutSubtreeIfNeeded()
        }
    }

    private func inWindow(_ view: NSView) -> NSRect {
        view.convert(view.bounds, to: nil)
    }

    private func firstSubview<View: NSView>(of type: View.Type, in view: NSView) -> View? {
        for subview in view.subviews {
            if let match = subview as? View { return match }
            if let match = firstSubview(of: type, in: subview) { return match }
        }
        return nil
    }

    private func newFolder(_ name: String) -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        folder = directory
        return directory
    }

    /// Draws the host's line and returns its frame in the window, after reading that it shows at the safe-area top,
    /// below the toolbar.
    private func drawTheLine(
        _ viewer: ViewerViewController, file: StaticString = #filePath, line: UInt = #line
    ) throws -> NSRect {
        viewer.surfaceHost.showResetLine(ViewMemoryWords.viewReset)
        layOut(viewer)
        let resetLine = try XCTUnwrap(viewer.surfaceHost.resetLine, file: file, line: line)
        XCTAssertFalse(resetLine.isHiddenOrHasHiddenAncestor, file: file, line: line)
        let frame = inWindow(resetLine)
        XCTAssertFalse(frame.isEmpty, "the line has a frame, found \(frame)", file: file, line: line)
        let visible = window.contentLayoutRect
        XCTAssertEqual(frame.maxY, visible.maxY, accuracy: 0.5,
                       "the line starts below the toolbar, found \(frame.maxY) pt against \(visible.maxY) pt",
                       file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, visible.minY - 0.5, file: file, line: line)
        return frame
    }

    /// The shape of Kraken2's case. With no line the surface pads its own band and its first row starts below the
    /// toolbar. With the line, the surface and its first row start at the line's bottom. Without it again, the first
    /// row pads its own band.
    private func assertTheLineShowsBelowTheToolbar(
        _ viewer: ViewerViewController, surface: NSView, firstRow: NSView?, name: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        layOut(viewer)
        let visible = window.contentLayoutRect
        XCTAssertGreaterThan(viewer.view.safeAreaInsets.top, 0, "the viewer runs under the title bar and toolbar",
                             file: file, line: line)
        if let firstRow {
            XCTAssertEqual(inWindow(firstRow).maxY, visible.maxY, accuracy: 0.5,
                           "with no line, \(name) pads its own band and its first row starts below the toolbar",
                           file: file, line: line)
        }

        let lineFrame = try drawTheLine(viewer, file: file, line: line)

        XCTAssertEqual(inWindow(surface).maxY, lineFrame.minY, accuracy: 0.5,
                       "the surface's top follows the line's bottom", file: file, line: line)
        if let firstRow {
            XCTAssertEqual(inWindow(firstRow).maxY, lineFrame.minY, accuracy: 0.5,
                           "\(name)'s first row starts at the line's bottom, with no band of a toolbar's height above it",
                           file: file, line: line)
        }

        viewer.surfaceHost.removeResetLine()
        layOut(viewer)
        XCTAssertNil(viewer.surfaceHost.resetLine, file: file, line: line)
        XCTAssertEqual(inWindow(surface).maxY, inWindow(viewer.view).maxY, accuracy: 0.5,
                       "\(name) is back on its own pin at the container's edge", file: file, line: line)
        if let firstRow {
            XCTAssertEqual(inWindow(firstRow).maxY, visible.maxY, accuracy: 0.5, "and pads its own band again",
                           file: file, line: line)
        }
    }

    func testTheLineShowsBelowTheToolbarAndNvdsSummaryBarStartsAtItsBottom() throws {
        let viewer = makeViewer()
        let controller = NvdResultViewController()
        _ = try viewer.showSurface(.analysis(.nvd), input: controller, as: NvdSurface.self)
        XCTAssertFalse(try XCTUnwrap(viewer.installedSurface).pinsTopToSafeArea, "NVD keeps the default")

        // The summary bar reads where the surface stands in its window and not the safe-area guide, which stays one
        // move behind the surface (NVD-LINE-FIRST-ROW-SAFE-AREA-LAG), so its first row follows the line as the others do.
        try assertTheLineShowsBelowTheToolbar(viewer, surface: controller.view, firstRow: controller.summaryBar, name: "NVD")
    }

    /// Lets the run loop take one turn, as the display cycle does between a layout and the next frame. The wait helper
    /// spins the loop once for a condition that holds on its second check, and sleeps nowhere.
    private func letTheRunLoopTakeATurn() {
        var checks = 0
        waitUntilOnRunLoop { checks += 1; return checks > 1 }
    }

    /// NVD's summary bar and the line in the window, with the numbers that place the bar, for a failure to quote.
    private func nvdFirstRow(
        _ controller: NvdResultViewController, _ viewer: ViewerViewController
    ) -> (bar: NSRect, line: NSRect?, words: String) {
        let bar = inWindow(controller.summaryBar)
        let line = viewer.surfaceHost.resetLine.map(inWindow)
        let guide = controller.view.convert(controller.view.safeAreaLayoutGuide.frame, to: nil)
        let words = "the bar spans \(bar.minY) to \(bar.maxY) pt and the line \(line.map { "\($0.minY) to \($0.maxY)" } ?? "is gone")"
            + ", the controller's view tops out at \(inWindow(controller.view).maxY), its safe-area inset is "
            + "\(controller.view.safeAreaInsets.top), its guide tops out at \(guide.maxY) and it needs layout: "
            + "\(controller.view.needsLayout)"
        return (bar, line, words)
    }

    /// NVD-LINE-FIRST-ROW-SAFE-AREA-LAG (probe). The summary bar pins its top to the controller's safe-area guide, so it
    /// must start at the line's bottom on the first layout with the line and on the run-loop turn after it, with no blank
    /// band under the line and no overlap with it, and below the toolbar again once the line goes (Reset View). The
    /// window is on screen, as the app's is. A folder that changed draws the line with the install. A kept view draws it
    /// when the database is in (`NvdSurface.viewMemoryLoadIsPending`), after the surface's first layouts.
    private func assertNvdsSummaryBarFollowsTheLine(
        lineAfterTheFirstLayouts: Bool, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let viewer = makeViewer()
        window.orderFrontRegardless()
        layOut(viewer)
        let controller = NvdResultViewController()
        _ = try viewer.showSurface(.analysis(.nvd), input: controller, as: NvdSurface.self)
        if lineAfterTheFirstLayouts { layOut(viewer) }
        viewer.surfaceHost.showResetLine(ViewMemoryWords.viewReset)

        window.layoutIfNeeded()
        let first = nvdFirstRow(controller, viewer)
        letTheRunLoopTakeATurn()
        let next = nvdFirstRow(controller, viewer)
        window.layoutIfNeeded()
        let later = nvdFirstRow(controller, viewer)
        let firstLine = try XCTUnwrap(first.line, "the line shows", file: file, line: line)
        XCTAssertEqual(first.bar.maxY, firstLine.minY, accuracy: 0.5,
                       "on its first layout with the line, NVD's summary bar starts at the line's bottom, but \(first.words)",
                       file: file, line: line)
        let nextLine = try XCTUnwrap(next.line, "the line still shows", file: file, line: line)
        XCTAssertEqual(next.bar.maxY, nextLine.minY, accuracy: 0.5,
                       "after the next run-loop turn, it starts at the line's bottom, but \(next.words), and one layout "
                       + "later \(later.words)", file: file, line: line)

        viewer.surfaceHost.removeResetLine()
        window.layoutIfNeeded()
        let gone = nvdFirstRow(controller, viewer)
        letTheRunLoopTakeATurn()
        let goneNext = nvdFirstRow(controller, viewer)
        window.layoutIfNeeded()
        let goneLater = nvdFirstRow(controller, viewer)
        let visible = window.contentLayoutRect
        XCTAssertEqual(gone.bar.maxY, visible.maxY, accuracy: 0.5,
                       "once the line goes, the summary bar starts below the toolbar on the first layout, but \(gone.words)",
                       file: file, line: line)
        XCTAssertEqual(goneNext.bar.maxY, visible.maxY, accuracy: 0.5,
                       "and after the next run-loop turn, but \(goneNext.words), and one layout later \(goneLater.words)",
                       file: file, line: line)

        // A resize keeps the bar below the toolbar with no line, and at the line's bottom with it.
        window.setContentSize(NSSize(width: 900, height: 620))
        window.layoutIfNeeded()
        let resizedGone = nvdFirstRow(controller, viewer)
        XCTAssertEqual(resizedGone.bar.maxY, window.contentLayoutRect.maxY, accuracy: 0.5,
                       "after a resize with no line, the summary bar starts below the toolbar, but \(resizedGone.words)",
                       file: file, line: line)
        viewer.surfaceHost.showResetLine(ViewMemoryWords.viewReset)
        window.layoutIfNeeded()
        let resized = nvdFirstRow(controller, viewer)
        let resizedLine = try XCTUnwrap(resized.line, "the line shows after a resize", file: file, line: line)
        XCTAssertEqual(resized.bar.maxY, resizedLine.minY, accuracy: 0.5,
                       "after a resize with the line, the summary bar starts at the line's bottom, but \(resized.words)",
                       file: file, line: line)
    }

    func testNvdsSummaryBarFollowsTheLineThatShowsWithTheInstall() throws {
        try assertNvdsSummaryBarFollowsTheLine(lineAfterTheFirstLayouts: false)
    }

    func testNvdsSummaryBarFollowsTheLineThatShowsAfterTheFirstLayouts() throws {
        try assertNvdsSummaryBarFollowsTheLine(lineAfterTheFirstLayouts: true)
    }

    func testTheLineShowsBelowTheToolbarAndCzIdsSummaryBarStartsAtItsBottom() throws {
        let viewer = makeViewer()
        let directory = newFolder("ViewportHostLineCzId")
        let hostDefaults = HostDefaultsRestorer(keysContaining: directory.lastPathComponent)
        defer { hostDefaults.restore() }
        let bundle = directory.appendingPathComponent("cz-id-line", isDirectory: true)
        let converted = try CzIdDataConverter.convertTaxonReport(
            at: SafetyNetPaths.fixture("czid/minimal_taxon_report.tsv"), outputDirectory: bundle
        )
        let controller = CzIdResultViewController()
        controller.configure(result: converted.result, manifest: try XCTUnwrap(converted.manifest), bundleURL: bundle)
        _ = try viewer.showSurface(.analysis(.czId), input: controller, as: CzIdSurface.self)
        XCTAssertFalse(try XCTUnwrap(viewer.installedSurface).pinsTopToSafeArea, "CZ ID keeps the default")
        let summaryBar = try XCTUnwrap(firstSubview(of: TaxonomySummaryBar.self, in: controller.view))

        try assertTheLineShowsBelowTheToolbar(
            viewer, surface: controller.view, firstRow: summaryBar, name: "CZ ID"
        )
    }

    func testTheLineShowsBelowTheToolbarAndTheTreesToolbarRowStartsAtItsBottom() throws {
        let viewer = makeViewer()
        let bundle = try RoutingSafetyNetFixtures.phylogeneticTreeBundle(in: newFolder("ViewportHostLineTree"))
        let surface = try viewer.showSurface(.bundle(.phylogeneticTree), input: bundle, as: PhylogeneticTreeSurface.self)
        let controller = try XCTUnwrap(surface.controller)
        XCTAssertFalse(surface.pinsTopToSafeArea, "the tree keeps the default")

        try assertTheLineShowsBelowTheToolbar(
            viewer, surface: controller.view, firstRow: controller.toolbarContainer, name: "the tree"
        )
    }

    // MARK: - MHC, a SwiftUI view in a hosting controller

    private static var mhcModel: MHCReferenceBundleViewportModel {
        MHCReferenceBundleViewportModel(
            bundleURL: URL(fileURLWithPath: "/nonexistent/HostLine.lungfishmhcref"),
            title: "Host line test",
            fastaText: ">M1\nACGT\n",
            isFastaPreviewTruncated: false,
            fastaFileSize: 9,
            referenceCount: 1,
            definitionSummaries: [],
            embeddedReferenceBundleURL: nil,
            embeddedReferenceManifest: nil,
            warnings: []
        )
    }

    private func showMHC() throws -> (viewer: ViewerViewController, hostingView: NSView) {
        let viewer = makeViewer()
        let controller = NSHostingController(rootView: MHCReferenceBundleViewport(model: Self.mhcModel, onEditHaplotypes: {}))
        let surface = try viewer.showSurface(.bundle(.mhcReference), input: controller, as: MHCReferenceBundleSurface.self)
        XCTAssertFalse(surface.pinsTopToSafeArea, "MHC keeps the default")
        layOut(viewer)
        return (viewer, controller.view)
    }

    /// How far below the top of `view` its first drawn pixel lies, in points, read from a bitmap of the view. SwiftUI
    /// draws a hosting view's content, and the hosting view's accessibility tree has no children in a unit test, so the
    /// pixels are where the header's place can be read. Nil when nothing draws in the top 300 pt.
    private func firstDrawnRow(of view: NSView) -> CGFloat? {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let background = rep.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB) else { return nil }
        let scale = CGFloat(rep.pixelsHigh) / view.bounds.height
        for row in 0..<min(rep.pixelsHigh, Int(300 * scale)) {
            for column in stride(from: 0, to: rep.pixelsWide, by: 3) {
                guard let color = rep.colorAt(x: column, y: row)?.usingColorSpace(.deviceRGB) else { continue }
                let drawn = abs(color.alphaComponent - background.alphaComponent) > 0.1
                    || abs(color.redComponent - background.redComponent) > 0.1
                    || abs(color.greenComponent - background.greenComponent) > 0.1
                    || abs(color.blueComponent - background.blueComponent) > 0.1
                if drawn { return CGFloat(row) / scale }
            }
        }
        return nil
    }

    /// F2-M4 of the 2026.11.17 walk looked for a blank band of the toolbar's height above MHC's header, which a hosting
    /// view that kept its old safe-area inset would open below the line. With no line the header clears the band itself,
    /// and below the line the hosting view starts at the line's bottom, has no inset left, and draws its header there.
    func testTheLineShowsBelowTheToolbarAndMHCsHeaderStartsAtItsBottom() throws {
        let (viewer, hostingView) = try showMHC()
        let band = viewer.view.safeAreaInsets.top
        XCTAssertGreaterThan(band, 0, "the viewer runs under the title bar and toolbar")
        XCTAssertEqual(hostingView.safeAreaInsets.top, band, accuracy: 0.5,
                       "with no line, the SwiftUI view runs under the toolbar")
        let before = try XCTUnwrap(firstDrawnRow(of: hostingView), "the header draws")
        XCTAssertGreaterThanOrEqual(before, band - 0.5,
                                    "with no line, the header clears the band itself, found it \(before) pt below the top")

        let lineFrame = try drawTheLine(viewer)

        XCTAssertEqual(inWindow(hostingView).maxY, lineFrame.minY, accuracy: 0.5,
                       "the viewer's top follows the line's bottom")
        XCTAssertEqual(hostingView.safeAreaInsets.top, 0, accuracy: 0.5,
                       "no band is left for the header to clear, so it starts at the line's bottom")
        let after = try XCTUnwrap(firstDrawnRow(of: hostingView), "the header draws below the line")
        XCTAssertLessThan(after, band / 2,
                          "no blank band opens above the header, found it \(after) pt below the line's bottom")

        viewer.surfaceHost.removeResetLine()
        layOut(viewer)
        XCTAssertEqual(hostingView.safeAreaInsets.top, band, accuracy: 0.5,
                       "without the line the SwiftUI view runs under the toolbar again")
        let back = try XCTUnwrap(firstDrawnRow(of: hostingView), "the header draws again")
        XCTAssertGreaterThanOrEqual(back, band - 0.5, "and the header clears the band itself again, found \(back) pt")
    }
}
