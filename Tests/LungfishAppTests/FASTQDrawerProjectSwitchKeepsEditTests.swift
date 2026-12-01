// FASTQDrawerProjectSwitchKeepsEditTests.swift - An edit typed in the FASTQ drawer outlives opening another project into the window
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X7-6, row FASTQ-DRAWER-PROJECT-SWITCH-UNPINNED (tsv:147, review DRAWERS-3-UX check 1). Opening
// another project into the window reaches the drawer's keep step by reading only: `resetWindowForProjectChange` clears
// the viewport, the surface host removes the FASTQ dashboard, and the surface's `willDeactivate` runs the keep step and
// then takes the drawer down. No test typed an edit and then switched the project. A loss on that route would be an S1,
// since the edit would go with no words.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport

@MainActor
final class FASTQDrawerProjectSwitchKeepsEditTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-project-switch")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// The person renames a saved sample in the drawer's table, does not press Save, and opens another project into
    /// the window. The name they typed is in the dataset's sidecar, and no sheet was needed to say so.
    func testAnEditTypedInTheDrawerIsKeptWhenAnotherProjectIsOpenedIntoTheWindow() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        var asked: [NSAlert] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { alert, _ in asked.append(alert) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEdit = present }
        let dataset = try await fastq(named: "First", savedSampleName: "Saved name")

        try show(dataset, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
        try type("Typed name", intoSampleNameOfRow: 0, in: drawer)
        XCTAssertEqual(sampleName(savedFor: dataset), "Saved name", "Precondition: the typed name is not saved yet")

        harness.split.resetWindowForProjectChange()

        XCTAssertEqual(sampleName(savedFor: dataset), "Typed name", "the typed sample name was lost when another project was opened")
        XCTAssertNil(viewer.fastqMetadataDrawerView, "Precondition: the drawer stayed after the project changed")
        XCTAssertEqual(asked.count, 0, "an edit that was saved showed a sheet")
    }

    /// When the edit cannot be written as the project changes, because the reads are gone, a sheet on the window says
    /// so and names the dataset, as it does when the person selects another dataset.
    func testAnEditThatCannotBeKeptIsSaidInASheetWhenAnotherProjectIsOpenedIntoTheWindow() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        var asked: [(alert: NSAlert, window: NSWindow?)] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { asked.append(($0, $1)) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEdit = present }
        let dataset = try await fastq(named: "First", savedSampleName: "Saved name")

        try show(dataset, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        try type("Typed name", intoSampleNameOfRow: 0, in: try XCTUnwrap(viewer.fastqMetadataDrawerView))
        try FileManager.default.removeItem(at: dataset)

        harness.split.resetWindowForProjectChange()

        XCTAssertEqual(asked.count, 1, "the edit that could not be kept was dropped with no sheet")
        let alert = try XCTUnwrap(asked.first?.alert)
        XCTAssertTrue(asked.first?.window === harness.window, "the sheet was not put on the project's window")
        XCTAssertEqual(alert.messageText, "The FASTQ drawer's edits for illumina-reads were not saved.")
        XCTAssertTrue(alert.informativeText.contains("The settings saved earlier are unchanged."), alert.informativeText)
        XCTAssertEqual(alert.buttons.map(\.title), ["OK"])
    }

    /// Control: a drawer the person only looked at writes nothing when the project changes.
    func testADrawerWithNoEditWritesNothingWhenAnotherProjectIsOpenedIntoTheWindow() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let dataset = try await fastq(named: "First", savedSampleName: "Saved name")
        let sidecar = FASTQMetadataStore.metadataURL(for: dataset)
        let before = try Data(contentsOf: sidecar)

        try show(dataset, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        XCTAssertNotNil(viewer.fastqMetadataDrawerView, "the drawer did not open")
        harness.split.resetWindowForProjectChange()

        XCTAssertEqual(try Data(contentsOf: sidecar), before, "leaving a drawer with no edit rewrote the sidecar")
    }

    // MARK: - Fixture

    /// A FASTQ bundle with cached statistics, and a saved sample row named `savedSampleName` when one is given.
    private func fastq(named name: String, savedSampleName: String?) async throws -> URL {
        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent(name, isDirectory: true))
        guard let savedSampleName else { return fastq }
        var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = FASTQDemultiplexMetadata(sampleAssignments: [
            FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: savedSampleName, forwardBarcodeID: "bc01"),
        ])
        try FASTQMetadataStore.write(persisted, for: fastq)
        return fastq
    }

    private func show(_ fastq: URL, in viewer: ViewerViewController, file: StaticString = #filePath, line: UInt = #line) throws {
        let opened = viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: fastq
        )
        XCTAssertTrue(opened, "the dashboard of \(fastq.lastPathComponent) did not open", file: file, line: line)
    }

    private func sampleName(savedFor fastq: URL) -> String? {
        FASTQMetadataStore.load(for: fastq)?.demultiplexMetadata?.sampleAssignments.first?.sampleName
    }

    /// What the table does when a person ends typing in a cell: it hands the cell's text to its data source.
    private func type(_ text: String, intoSampleNameOfRow row: Int, in drawer: FASTQMetadataDrawerView) throws {
        let table = try XCTUnwrap(Self.tables(in: drawer).first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
                                  "the drawer has no sample table")
        let column = try XCTUnwrap(table.tableColumn(withIdentifier: .init("sampleName")))
        XCTAssertGreaterThan(table.numberOfRows, row, "the sample table has no row \(row)")
        drawer.tableView(table, setObjectValue: text, for: column, row: row)
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        view.subviews.flatMap { subview in (subview as? NSTableView).map { [$0] } ?? tables(in: subview) }
    }
}
