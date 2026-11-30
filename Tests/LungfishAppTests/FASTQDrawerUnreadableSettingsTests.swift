// FASTQDrawerUnreadableSettingsTests.swift - The FASTQ drawer says when it cannot read a dataset's saved settings
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// backlog-zero lane W5-8, FASTQ-DRAWER-UNREADABLE-SIDECAR-LOOP, the drawer half (ruling UX-a items (a) and (b)). A
// sidecar that exists and does not decode opened an empty drawer with no words, and every Save then showed a sheet
// with only OK that told the person to check that the folder can be written. The drawer now says it cannot read the
// settings, and Save's sheet offers Set Aside and Save, which keeps the old file beside the new one, or Cancel.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport

@MainActor
final class FASTQDrawerUnreadableSettingsTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-unreadable-settings")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// Bytes the store cannot decode, as lane L9's tests write them.
    private static let unreadableSidecar = Data("{ \"recordedReadCount\": ".utf8)

    /// Item (a). The drawer opens on a sidecar it cannot decode and says so in one status line that names the dataset
    /// and the reason, where it said "No FASTQ sample metadata loaded." as if nothing were saved.
    func testADrawerOpenedOnSettingsItCannotReadSaysSoInItsStatusLine() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let dataset = try await unreadableDataset()
        let reason = try Self.bareReason(for: dataset)

        try show(dataset, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")

        XCTAssertEqual(
            Self.statusLine(of: drawer), "LGE cannot read the saved drawer settings of illumina-reads (\(reason)).",
            "the drawer opened on settings it cannot read with no words"
        )
    }

    /// Item (b). Save on settings the drawer cannot read asks, with Set Aside and Save and Cancel, where it showed a
    /// sheet with only OK. Cancel writes nothing and keeps the edit. Set Aside and Save moves the old file beside itself
    /// as `<sidecar>.unreadable-<date>`, its bytes as they were, and then saves the edit. Nothing is deleted.
    func testSaveOnSettingsItCannotReadSetsTheOldFileAsideOnlyWhenThePersonSaysSo() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let dataset = try await unreadableDataset()
        let sidecar = FASTQMetadataStore.metadataURL(for: dataset)
        let reason = try Self.bareReason(for: dataset)
        var asked: [(alert: NSAlert, answer: @MainActor (NSApplication.ModalResponse) -> Void)] = []
        let present = ViewerViewController.presentUnreadableFASTQDrawerSettings
        ViewerViewController.presentUnreadableFASTQDrawerSettings = { alert, _, answer in asked.append((alert, answer)) }
        defer { ViewerViewController.presentUnreadableFASTQDrawerSettings = present }
        var refused: [NSAlert] = []
        let presentRefusal = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { alert, _ in refused.append(alert) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEdit = presentRefusal }

        try show(dataset, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
        try XCTUnwrap(Self.button(sending: "addClicked:", in: drawer), "the drawer has no Add").performClick(nil)
        let save = try XCTUnwrap(Self.button(sending: "saveClicked:", in: drawer), "the drawer has no Save")

        save.performClick(nil)

        XCTAssertEqual(refused.map(\.messageText), [], "Save on settings it cannot read gave the sheet with only OK")
        XCTAssertEqual(asked.count, 1, "Save on settings it cannot read did not ask what to do")
        let alert = try XCTUnwrap(asked.first?.alert)
        XCTAssertEqual(alert.messageText, "LGE cannot read the saved drawer settings of illumina-reads.")
        XCTAssertEqual(alert.buttons.map(\.title), ["Set Aside and Save", "Cancel"])
        XCTAssertFalse(alert.informativeText.contains("can be written"), alert.informativeText)

        asked[0].answer(.alertSecondButtonReturn)

        XCTAssertEqual(try Data(contentsOf: sidecar), Self.unreadableSidecar, "Cancel changed the file it could not read")
        XCTAssertEqual(try setAside(beside: sidecar), [], "Cancel set the file aside")
        XCTAssertTrue(drawer.hasWaitingEdit, "Cancel dropped the edit")
        XCTAssertEqual(Self.statusLine(of: drawer), "LGE cannot read the saved drawer settings of illumina-reads (\(reason)).")

        save.performClick(nil)
        XCTAssertEqual(asked.count, 2, "the second Save did not ask what to do")
        asked[1].answer(.alertFirstButtonReturn)

        let copies = try setAside(beside: sidecar)
        XCTAssertEqual(copies.count, 1, "Set Aside and Save left no one .unreadable- copy: \(copies.map(\.lastPathComponent))")
        XCTAssertEqual(try copies.first.map { try Data(contentsOf: $0) }, Self.unreadableSidecar, "the copy set aside does not hold the old bytes")
        XCTAssertEqual(FASTQMetadataStore.load(for: dataset)?.demultiplexMetadata?.sampleAssignments.count, 1,
                       "Set Aside and Save did not save the edit")
        XCTAssertFalse(drawer.hasWaitingEdit, "the saved edit still reads as waiting")
        XCTAssertEqual(refused.map(\.messageText), [], "Set Aside and Save gave the sheet with only OK")
        XCTAssertEqual(Self.statusLine(of: drawer), "Saved with this dataset. Demultiplex\u{2026} runs it.")
    }

    // MARK: - Fixture

    /// The files beside the sidecar that Set Aside and Save made.
    private func setAside(beside sidecar: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: sidecar.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(sidecar.lastPathComponent + ".unreadable-") }
    }

    /// A FASTQ bundle whose sidecar exists and does not decode.
    private func unreadableDataset() async throws -> URL {
        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent("First", isDirectory: true))
        try Self.unreadableSidecar.write(to: FASTQMetadataStore.metadataURL(for: fastq))
        return fastq
    }

    /// The store's own reason, without its closing period, as the status line puts it in brackets.
    private static func bareReason(for dataset: URL) throws -> String {
        do {
            _ = try FASTQMetadataStore.loadIfPresent(for: dataset)
        } catch {
            let reason = error.localizedDescription
            return reason.hasSuffix(".") ? String(reason.dropLast()) : reason
        }
        XCTFail("Precondition: the sidecar does not decode")
        return ""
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
