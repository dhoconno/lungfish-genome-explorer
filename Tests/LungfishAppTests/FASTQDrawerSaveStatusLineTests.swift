// FASTQDrawerSaveStatusLineTests.swift - The FASTQ drawer's Save says it saved only when it did
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// backlog-zero lane W5-8, FASTQ-DRAWER-SAVE-NO-EDIT-SAYS-SAVED (S4, review DRAWERS-3-UX check 5). A Save pressed with
// no edit, on a dataset whose write fails because its reads are gone, said "Saved with this dataset" under the sheet
// that said the edits were not saved, since the line read only whether an edit waits.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport

@MainActor
final class FASTQDrawerSaveStatusLineTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-save-status-line")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    func testASaveWithNoEditThatCannotWriteDoesNotSayItSaved() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let dataset = try await fastq(savedSampleName: "Saved name")
        var refused: [NSAlert] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { alert, _ in refused.append(alert) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEdit = present }

        try show(dataset, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
        XCTAssertFalse(drawer.hasWaitingEdit, "Precondition: no edit waits")
        try FileManager.default.removeItem(at: dataset)
        try XCTUnwrap(Self.button(sending: "saveClicked:", in: drawer), "the drawer has no Save").performClick(nil)

        XCTAssertEqual(refused.count, 1, "Precondition: the write failed and its sheet said so")
        let status = Self.statusLine(of: drawer) ?? ""
        XCTAssertFalse(status.contains("Saved with this dataset"), "a Save with no edit that could not write said it saved: \(status)")
        XCTAssertTrue(status.hasPrefix("Not saved."), "a Save with no edit that could not write did not say so: \(status)")
    }

    /// FASTQ-DRAWER-SAVE-LABEL-NO-SUCCESS-PIN. The common path: the person types, presses Save on a dataset that can be
    /// written, and the line says it saved. Only the failing press was pinned, so a write that left the edit waiting
    /// would have said "Not saved" here with no test red.
    func testASaveThatWritesSaysItSaved() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let dataset = try await fastq(savedSampleName: "Saved name")
        var refused: [NSAlert] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { alert, _ in refused.append(alert) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEdit = present }

        try show(dataset, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
        let table = try XCTUnwrap(
            Self.views(in: drawer).compactMap { $0 as? NSTableView }.first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
            "the drawer has no sample table"
        )
        drawer.tableView(table, setObjectValue: "Typed name", for: table.tableColumn(withIdentifier: .init("sampleName")), row: 0)
        try XCTUnwrap(Self.button(sending: "saveClicked:", in: drawer), "the drawer has no Save").performClick(nil)

        XCTAssertEqual(FASTQMetadataStore.load(for: dataset)?.demultiplexMetadata?.sampleAssignments.first?.sampleName, "Typed name",
                       "Precondition: Save wrote the typed name")
        XCTAssertEqual(refused.map(\.messageText), [], "a Save that wrote gave a refusal sheet")
        XCTAssertEqual(Self.statusLine(of: drawer), "Saved with this dataset. Demultiplex\u{2026} runs it.",
                       "a Save that wrote did not say it saved")
    }

    // MARK: - Fixture

    /// A FASTQ bundle with cached statistics and one saved sample row.
    private func fastq(savedSampleName: String) async throws -> URL {
        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent("First", isDirectory: true))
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

    private static func views(in view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + views(in: $0) }
    }

    private static func statusLine(of drawer: NSView) -> String? {
        views(in: drawer).compactMap { $0 as? FASTQDrawerStatusLabel }.first?.stringValue
    }

    private static func button(sending action: String, in drawer: NSView) -> NSButton? {
        views(in: drawer).compactMap { $0 as? NSButton }.first { $0.action == Selector((action)) }
    }
}
