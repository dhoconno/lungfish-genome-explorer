// TaxTriageResetViewBarTests.swift - The summary bar after Reset View (TAXTRIAGE-SUMMARY-BAR-HIDDEN-AFTER-RESET-VIEW)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane X7-7. On a result with no affected-result strip, View > Reset View took the host's line away and the
// Batch, Samples and Organisms bar went with it, under the toolbar, until the result was shown again. A surface that keeps
// the default pin starts at the container's edge and clears the toolbar with its own safe-area constraint, and the bar
// must stand where it stood before the line came.

import AppKit
import XCTest
@testable import LungfishTaxTriageUI
@testable import LungfishIO
@testable import LungfishKit
import LungfishWorkflow
import LungfishTestSupport

/// A toolbar with one item, so that the window's content layout starts below a toolbar as in the main window.
@MainActor
private final class OneItemToolbar: NSObject, NSToolbarDelegate {
    static let item = NSToolbarItem.Identifier("taxtriage-reset-bar-item")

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

@MainActor
final class TaxTriageResetViewBarTests: XCTestCase {

    func testTheSummaryBarKeepsItsPlaceBelowTheToolbarAfterResetViewTakesTheLineAway() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let kind = SurfaceKind.analysis(.taxtriage)
        let registry = SurfaceRegistry()
        registry.register(kind, factory: TaxTriageSurface.factory())
        let parent = NSViewController()
        parent.view = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let window = NSWindow(
            contentRect: parent.view.frame,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        let toolbarDelegate = OneItemToolbar()
        let toolbar = NSToolbar(identifier: "taxtriage-reset-bar-toolbar")
        toolbar.delegate = toolbarDelegate
        window.toolbar = toolbar
        window.contentView = parent.view
        defer {
            window.orderOut(nil)
            window.contentView = nil
            withExtendedLifetime(toolbarDelegate) {}
        }
        let host = ViewportHost(registry: registry, containerView: parent.view, parentController: parent)
        let controller = TaxTriageResultViewController()
        controller.layoutDefaults = TestDefaultsSuite(prefix: "TaxTriageResetViewBarTests").defaults
        _ = controller.view
        controller.configureFromDatabase(fixture.database, resultURL: fixture.root)
        host.show(kind: kind, input: controller)
        let surface = try XCTUnwrap(host.activeViewport as? TaxTriageSurface)
        let bar = controller.testSummaryBar
        func layOut() {
            window.layoutIfNeeded()
            parent.view.layoutSubtreeIfNeeded()
        }
        func barFrame() -> NSRect { bar.convert(bar.bounds, to: nil) }

        layOut()
        XCTAssertGreaterThan(parent.view.safeAreaInsets.top, 0, "the container runs under the title bar and toolbar")
        let before = barFrame()
        let visibleTop = window.contentLayoutRect.maxY
        XCTAssertLessThanOrEqual(before.maxY, visibleTop + 0.5, "the bar starts below the toolbar before any line")
        XCTAssertGreaterThan(before.height, 0)
        let start = surface.captureViewMemory()

        // The sequence of the session's reset: the line goes, the starting view comes back, the viewer announces it.
        host.showResetLine("Some of the view was not kept.")
        layOut()
        host.removeResetLine()
        _ = surface.restoreViewMemory(start, dataChanged: false)
        surface.announceViewMemory()
        layOut()

        let after = barFrame()
        XCTAssertFalse(bar.isHiddenOrHasHiddenAncestor, "Reset View left the summary bar hidden")
        XCTAssertGreaterThan(after.height, 0, "Reset View left the summary bar with no height, at \(after)")
        XCTAssertLessThanOrEqual(
            after.maxY, visibleTop + 0.5,
            "Reset View left the summary bar under the toolbar, its top at \(after.maxY) pt against the content layout's top at \(visibleTop) pt"
        )
        XCTAssertEqual(after.minY, before.minY, accuracy: 0.5, "the bar moved from \(before) to \(after)")
        XCTAssertEqual(after.height, before.height, accuracy: 0.5, "the bar changed its height from \(before) to \(after)")
    }

    // MARK: - Helpers

    private struct Fixture {
        let root: URL
        let database: TaxTriageDatabase

        init() throws {
            let fm = FileManager.default
            root = fm.temporaryDirectory
                .appendingPathComponent("TaxTriageResetViewBar-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            database = try TaxTriageDatabase.create(
                at: root.appendingPathComponent("taxtriage.sqlite"),
                rows: [Self.row(sample: "sample-1")],
                metadata: ["tool": "taxtriage"]
            )
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: root)
        }

        private static func row(sample: String) -> TaxTriageTaxonomyRow {
            TaxTriageTaxonomyRow(
                sample: sample, organism: "Alpha virus", taxId: 1001, status: nil, tassScore: 0.9, readsAligned: 40,
                uniqueReads: 20, pctReads: nil, pctAlignedReads: nil, coverageBreadth: 50, meanCoverage: nil, meanDepth: nil,
                confidence: "High", k2Reads: nil, parentK2Reads: nil, giniCoefficient: nil, meanBaseQ: nil, meanMapQ: nil,
                mapqScore: nil, disparityScore: nil, minhashScore: nil, diamondIdentity: nil, k2DisparityScore: nil,
                siblingsScore: nil, breadthWeightScore: nil, hhsPercentile: nil, isAnnotated: nil, annClass: nil,
                microbialCategory: nil, highConsequence: nil, isSpecies: nil, pathogenicSubstrains: nil, sampleType: nil,
                bamPath: "\(sample)/minimap2/\(sample).bam", bamIndexPath: "\(sample)/minimap2/\(sample).bam.bai",
                primaryAccession: "NC_1001", accessionLength: 10_000
            )
        }
    }
}
