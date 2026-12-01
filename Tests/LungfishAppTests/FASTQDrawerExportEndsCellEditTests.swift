// FASTQDrawerExportEndsCellEditTests.swift - Export keeps a sample name that is still being typed in its cell
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X7-1, row FASTQ-DRAWER-EXPORT-SKIPS-CELL-EDIT. Save, Demultiplex… and Detect end a cell edit
// before they read the drawer's rows (lane DRW). Export froze the rows at the click without ending it, so a name still
// being typed in a cell was left out of the exported file. The drawer's Export panel is now shown through
// `FASTQMetadataDrawerView.presentExportPanel`, which this test replaces, since a real `NSSavePanel` writes the defaults
// key `NSOSPLastRootDirectory` into the test run.

import AppKit
import XCTest
import LungfishIO
@testable import LungfishApp

@MainActor
final class FASTQDrawerExportEndsCellEditTests: XCTestCase {
    /// The drawer alone in a window, on the Demux tab, with one saved sample row. It names a dataset that is never read.
    private func hostedDemuxDrawer() -> (FASTQMetadataDrawerView, NSWindow) {
        let drawer = FASTQMetadataDrawerView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1237, height: 420), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = drawer
        drawer.configure(
            fastqURL: FileManager.default.temporaryDirectory.appendingPathComponent("x7-1-export-never-read.fastq"),
            metadata: FASTQDemultiplexMetadata(sampleAssignments: [
                FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
            ])
        )
        window.makeKeyAndOrderFront(nil)
        drawer.selectDemuxTab()
        drawer.layoutSubtreeIfNeeded()
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }
        return (drawer, window)
    }

    private static func views(in view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { views(in: $0) }
    }

    func testExportKeepsASampleNameStillBeingTypedInItsCell() throws {
        let (drawer, window) = hostedDemuxDrawer()
        let table = try XCTUnwrap(
            Self.views(in: drawer).compactMap { $0 as? NSTableView }
                .first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
            "the Demux tab has no sample table"
        )
        table.editColumn(table.column(withIdentifier: .init("sampleName")), row: 0, with: nil, select: true)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the name cell did not start an edit")
        editor.insertText("Typed name", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        XCTAssertEqual(table.editedRow, 0, "Precondition: the name is still being typed in its cell")
        XCTAssertEqual(drawer.currentMetadata().sampleAssignments.first?.sampleName, "Saved name",
                       "Precondition: the drawer does not hold the typed name yet")

        var presented: [String] = []
        let panelPresenter = FASTQMetadataDrawerView.presentExportPanel
        FASTQMetadataDrawerView.presentExportPanel = { panel, _, _ in presented.append(panel.nameFieldStringValue) }
        defer { FASTQMetadataDrawerView.presentExportPanel = panelPresenter }

        let export = try XCTUnwrap(
            Self.views(in: drawer).compactMap { $0 as? NSButton }.first { $0.action == NSSelectorFromString("exportClicked:") },
            "the drawer has no Export button"
        )
        export.performClick(nil)

        XCTAssertEqual(presented, ["demux-pattern.csv"], "Export did not reach its file panel")
        XCTAssertEqual(table.editedRow, -1, "Export left the name's cell open for editing")
        XCTAssertEqual(drawer.currentMetadata().sampleAssignments.first?.sampleName, "Typed name",
                       "Export froze the rows without the sample name still being typed in its cell")
    }
}
