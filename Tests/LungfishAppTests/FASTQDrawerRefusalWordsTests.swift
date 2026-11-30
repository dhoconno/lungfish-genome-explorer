// FASTQDrawerRefusalWordsTests.swift - Every refusal of the FASTQ drawer's Detect, Save and leave routes shows true words
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// backlog-zero wave 2 lane X1-9. Detect with no dataset or an unknown kit only logged (DEMUX-DETECT-NO-DATASET-URL-NO-WORDS),
// a keep sheet with no window was dropped (FASTQ-DRAWER-KEEP-NO-WINDOW-NO-SHEET), Refresh QC set a settings file aside with
// no word to the person (FASTQ-DRAWER-UNREADABLE-SIDECAR-LOOP), Save's sheet said the earlier settings were unchanged after
// it had set them aside (FASTQ-DRAWER-SAVE-MOVE-THEN-WRITE-FAIL-WORDS), and the leave sheet gave folder advice for settings
// that do not decode (FASTQ-DRAWER-UNDECODABLE-LEAVE-SHEET). The seams stand in for the sheets, so no test opens a real one.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishTestSupport

@MainActor
final class FASTQDrawerRefusalWordsTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-refusal-words")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// Bytes the store cannot decode, as the other drawer tests write them.
    private static let unreadableSidecar = Data("{ \"recordedReadCount\": ".utf8)

    // MARK: - Row 1, DEMUX-DETECT-NO-DATASET-URL-NO-WORDS

    /// Detect with no FASTQ dataset in the viewer gave a log line and no words. It gives a sheet that says what is
    /// missing and what to do.
    func testDetectWithNoDatasetSaysSoInASheet() throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        var asked: [(alert: NSAlert, window: NSWindow?)] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { asked.append(($0, $1)) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEdit = present }
        XCTAssertNil(viewer.currentFASTQDatasetURL, "Precondition: the viewer shows no FASTQ dataset")

        viewer.fastqMetadataDrawerViewDidRequestScout(
            FASTQMetadataDrawerView(delegate: viewer), step: DemultiplexStep(label: "Barcodes", barcodeKitID: "no-such-kit")
        )

        XCTAssertEqual(asked.count, 1, "Detect with no FASTQ dataset showed no words")
        let alert = try XCTUnwrap(asked.first?.alert)
        XCTAssertEqual(alert.messageText, "Detect needs a FASTQ dataset.")
        XCTAssertEqual(
            alert.informativeText,
            "No FASTQ dataset is open in this drawer, so there are no reads to search for barcodes. Open a FASTQ dataset, then press Detect again."
        )
        XCTAssertEqual(alert.buttons.map(\.title), ["OK"])
    }

    /// Detect on a kit id the registry lacks gave a log line and no words. It gives a sheet that names the id.
    func testDetectOnAKitTheRegistryLacksSaysSoInASheet() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        var asked: [(alert: NSAlert, window: NSWindow?)] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { asked.append(($0, $1)) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEdit = present }
        let dataset = try await unreadableOrReadableDataset(sidecar: nil)
        try show(dataset, in: viewer)

        viewer.fastqMetadataDrawerViewDidRequestScout(
            FASTQMetadataDrawerView(delegate: viewer), step: DemultiplexStep(label: "Barcodes", barcodeKitID: "no-such-kit")
        )

        XCTAssertEqual(asked.count, 1, "Detect on a kit the registry lacks showed no words")
        let alert = try XCTUnwrap(asked.first?.alert)
        XCTAssertEqual(alert.messageText, "Detect cannot search this kit.")
        XCTAssertEqual(
            alert.informativeText,
            "Detect searches only the barcode kits built into LGE, and the chosen kit, \"no-such-kit\", is not one of them. Choose a built-in kit in the Kit list, then press Detect again."
        )
        XCTAssertEqual(alert.buttons.map(\.title), ["OK"])
    }

    // MARK: - Row 2, FASTQ-DRAWER-KEEP-NO-WINDOW-NO-SHEET

    /// The presenter did nothing with no window, so a keep that failed left a log line only. It runs the alert
    /// app-modal, as `FailurePresenter` does. A recording alert stands in, so the test never blocks on a real one.
    func testTheKeepSheetStillShowsWhenTheViewerHasNoWindow() {
        let alert = RecordingAlert()
        alert.messageText = "The FASTQ drawer's edits for illumina-reads were not saved."

        ViewerViewController.presentUnkeptFASTQDrawerEdit(alert, nil)

        XCTAssertEqual(alert.modalRuns, 1, "a keep that failed with no window gave no sheet at all")
    }

    // MARK: - Row 3, FASTQ-DRAWER-UNREADABLE-SIDECAR-LOOP

    /// Refresh QC Summary sets a settings file it cannot read aside and writes a fresh one, so the drawer opened with no
    /// sample rows and no word. It now says that the file could not be read and was set aside, and names the copy.
    func testTheDrawerSaysThatRefreshQCSetTheUnreadableSettingsAside() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let (bundle, dataset) = try await unreadableBundle()
        try await refreshQCSummary(of: bundle, fastq: dataset)
        let copies = try setAside(beside: FASTQMetadataStore.metadataURL(for: dataset))
        XCTAssertEqual(copies.count, 1, "Precondition: Refresh QC Summary set the file aside. Files: \(copies.map(\.lastPathComponent))")
        XCTAssertNotNil(try FASTQMetadataStore.loadIfPresent(for: dataset), "Precondition: a fresh sidecar was written")

        try show(dataset, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")

        XCTAssertEqual(
            Self.statusLine(of: drawer),
            "LGE could not read the saved drawer settings of illumina-reads, so it set that file aside as \(copies[0].lastPathComponent) and kept it with the dataset. The drawer starts with new settings.",
            "the drawer opened with no word that the settings were set aside"
        )
    }

    // MARK: - Row 4, FASTQ-DRAWER-SAVE-MOVE-THEN-WRITE-FAIL-WORDS

    /// Set Aside and Save moves the file and then the write fails, since the reads are gone. The sheet said the settings
    /// saved earlier were unchanged, though that file had moved. It now says where the earlier file is.
    func testASaveThatSetsTheFileAsideAndThenCannotWriteSaysWhereTheEarlierFileIs() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let dataset = try await unreadableOrReadableDataset(sidecar: Self.unreadableSidecar)
        let sidecar = FASTQMetadataStore.metadataURL(for: dataset)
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
        try XCTUnwrap(Self.button(sending: "saveClicked:", in: drawer), "the drawer has no Save").performClick(nil)
        XCTAssertEqual(asked.count, 1, "Precondition: Save on settings it cannot read asked what to do")
        try FileManager.default.removeItem(at: dataset)

        asked[0].answer(.alertFirstButtonReturn)

        let copies = try setAside(beside: sidecar)
        XCTAssertEqual(copies.count, 1, "Precondition: the earlier file was set aside. Files: \(copies.map(\.lastPathComponent))")
        XCTAssertEqual(refused.count, 1, "the write that failed after the set-aside gave no sheet")
        let text = try XCTUnwrap(refused.first?.informativeText)
        XCTAssertFalse(text.contains("The settings saved earlier are unchanged"), "the sheet says the earlier file is unchanged, and it moved: \(text)")
        let reason = CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: dataset.path]).localizedDescription
        XCTAssertEqual(
            text,
            "\(reason) The settings saved earlier were set aside as \(copies[0].lastPathComponent) before the write, so that file holds them now and the dataset has no settings file. Check that illumina-reads is still in the project and that its folder can be written, then select it and make the edits again."
        )
    }

    /// X1-9 review SF1. Set Aside and Save whose move fails leaves the settings file where it was, still undecodable, so the
    /// leave sheet's new branch fired on Save's own failure and sent the person back to the Save that had just failed. The
    /// sheet keeps the folder advice, since the folder is what refused the move.
    func testASetAsideThatCannotMoveTheFileKeepsTheFolderAdvice() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let dataset = try await unreadableOrReadableDataset(sidecar: Self.unreadableSidecar)
        let sidecar = FASTQMetadataStore.metadataURL(for: dataset)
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
        try XCTUnwrap(Self.button(sending: "saveClicked:", in: drawer), "the drawer has no Save").performClick(nil)
        XCTAssertEqual(asked.count, 1, "Precondition: Save on settings it cannot read asked what to do")
        let folder = sidecar.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

        asked[0].answer(.alertFirstButtonReturn)

        XCTAssertEqual(try setAside(beside: sidecar).count, 0, "Precondition: the folder refused the move")
        XCTAssertEqual(refused.count, 1, "the move that failed gave no sheet")
        let text = try XCTUnwrap(refused.first?.informativeText)
        XCTAssertTrue(text.contains("The settings saved earlier are unchanged."), text)
        XCTAssertTrue(text.contains("its folder can be written"), text)
        XCTAssertFalse(text.contains("which offers to set that file aside"), "the sheet sends the person back to the Save that just failed: \(text)")
    }

    // MARK: - Row 5, FASTQ-DRAWER-UNDECODABLE-LEAVE-SHEET

    /// Leaving the drawer with an edit on settings that do not decode gave the sheet with the folder advice. The reason is
    /// the settings file, so the sheet says so, says that nothing was saved, and says that Save offers to set it aside.
    /// The close route builds its sheet from the same words.
    func testLeavingADrawerWithAnEditOnSettingsItCannotReadDoesNotAdviseTheFolder() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        var asked: [NSAlert] = []
        let present = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { alert, _ in asked.append(alert) }
        defer { ViewerViewController.presentUnkeptFASTQDrawerEdit = present }
        let first = try await unreadableOrReadableDataset(sidecar: nil, named: "First", savedSampleName: "Saved name")
        let second = try await unreadableOrReadableDataset(sidecar: nil, named: "Second")
        try show(first, in: viewer)
        viewer.toggleFASTQMetadataDrawer()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
        drawer.updateSampleAssignments([FASTQSampleBarcodeAssignment(sampleID: "bc02", sampleName: "Typed", forwardBarcodeID: "bc02")])
        try Self.unreadableSidecar.write(to: FASTQMetadataStore.metadataURL(for: first))
        let reason = try Self.rawReason(for: first)
        let bare = reason.hasSuffix(".") ? String(reason.dropLast()) : reason

        try show(second, in: viewer)

        XCTAssertEqual(asked.count, 1, "an edit that could not be kept was dropped with no sheet")
        XCTAssertEqual(asked.first?.messageText, "The FASTQ drawer's edits for illumina-reads were not saved.")
        XCTAssertEqual(
            asked.first?.informativeText,
            "LGE cannot read the saved drawer settings of illumina-reads (\(bare)). Nothing was saved, and that file is as it was. Select it again, make the edits again and press Save, which offers to set that file aside."
        )
        let unkept = UnkeptFASTQDrawerEdit(datasetURL: first, reason: reason, window: nil)
        XCTAssertEqual(
            ViewerViewController.unkeptFASTQDrawerEditAlert(unkept, closingWindow: true).informativeText,
            "LGE cannot read the saved drawer settings of illumina-reads (\(bare)). Nothing was saved, and that file is as it was. The window closes when you press OK. Then open the project, select it, make the edits again and press Save, which offers to set that file aside."
        )
    }

    /// X1-9 review SF3. The Quit sheet gave the folder advice for settings that do not decode, as the leave sheet did before
    /// row 5. It names the settings file as the reason, and says that Save offers to set it aside.
    func testTheQuitSheetForSettingsItCannotReadDoesNotAdviseTheFolder() async throws {
        let dataset = try await unreadableOrReadableDataset(sidecar: Self.unreadableSidecar)
        let reason = try Self.rawReason(for: dataset)
        let bare = reason.hasSuffix(".") ? String(reason.dropLast()) : reason
        let unkept = UnkeptFASTQDrawerEdit(datasetURL: dataset, reason: reason, window: nil)
        XCTAssertEqual(
            FASTQDrawerEditQuitConfirmation.advice(for: [unkept]),
            "LGE cannot read the saved drawer settings of illumina-reads (\(bare)). Quit Anyway discards the edits. If you choose Don't Quit, they stay in the drawer: press Save, which offers to set that file aside."
        )
    }

    // MARK: - Fixture

    /// The files beside the sidecar that a set-aside made.
    private func setAside(beside sidecar: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: sidecar.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(sidecar.lastPathComponent + ".unreadable-") }
    }

    /// A FASTQ bundle, with the sidecar bytes given when there are any and a saved sample row when a name is given.
    private func unreadableOrReadableDataset(
        sidecar: Data?, named name: String = "First", savedSampleName: String? = nil
    ) async throws -> URL {
        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent(name, isDirectory: true))
        if let savedSampleName {
            var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
            persisted.demultiplexMetadata = FASTQDemultiplexMetadata(sampleAssignments: [
                FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: savedSampleName, forwardBarcodeID: "bc01"),
            ])
            try FASTQMetadataStore.write(persisted, for: fastq)
        }
        if let sidecar { try sidecar.write(to: FASTQMetadataStore.metadataURL(for: fastq)) }
        return fastq
    }

    private func unreadableBundle() async throws -> (bundle: URL, fastq: URL) {
        let (bundle, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent("First", isDirectory: true))
        try Self.unreadableSidecar.write(to: FASTQMetadataStore.metadataURL(for: fastq))
        return (bundle, fastq)
    }

    /// The store's own reason for the sidecar it cannot decode, as it reads.
    private static func rawReason(for dataset: URL) throws -> String {
        do {
            _ = try FASTQMetadataStore.loadIfPresent(for: dataset)
        } catch {
            return error.localizedDescription
        }
        XCTFail("Precondition: the sidecar does not decode")
        return ""
    }

    /// Refresh QC Summary on the bundle, by the importer's own route and a report the CLI would have written.
    private func refreshQCSummary(of bundle: URL, fastq: URL) async throws {
        let statistics = FASTQDatasetStatistics(
            readCount: 4, baseCount: 120, meanReadLength: 30, minReadLength: 30, maxReadLength: 30,
            medianReadLength: 30, n50ReadLength: 30, meanQuality: 40, q20Percentage: 100,
            q30Percentage: 100, gcContent: 0.5, readLengthHistogram: [30: 4],
            qualityScoreHistogram: [40: 120], perPositionQuality: []
        )
        let reportURL = root.appendingPathComponent("qc-summary.json")
        try JSONEncoder().encode(QCSummaryReportFixture(inputs: [.init(input: bundle.path, statistics: statistics)]))
            .write(to: reportURL, options: .atomic)
        try writeQCSummaryProvenance(reportURL: reportURL, sourceURL: fastq)
        let request = FASTQOperationLaunchRequest.refreshQCSummary(inputURLs: [bundle])
        _ = try await BundleFASTQOperationImporter(destinationDirectory: root).importOutputs(
            at: [reportURL], forResolvedRequest: request, originalRequest: request, outputDirectory: root
        )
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

/// An alert that counts an app-modal run instead of opening one.
private final class RecordingAlert: NSAlert {
    private(set) var modalRuns = 0

    override func runModal() -> NSApplication.ModalResponse {
        modalRuns += 1
        return .alertFirstButtonReturn
    }
}

private struct QCSummaryReportFixture: Codable {
    let inputs: [Entry]

    struct Entry: Codable {
        let input: String
        let statistics: FASTQDatasetStatistics
    }
}

private func writeQCSummaryProvenance(reportURL: URL, sourceURL: URL) throws {
    let startedAt = Date()
    let completedAt = startedAt.addingTimeInterval(0.1)
    let argv = ["lungfish-cli", "fastq", "qc-summary", sourceURL.path, "--output", reportURL.path]
    let step = try ProvenanceStep(
        toolName: "lungfish fastq qc-summary",
        toolVersion: WorkflowRun.currentAppVersion,
        argv: argv,
        inputs: [ProvenanceFileDescriptor.file(url: sourceURL, format: .fastq, role: .input)],
        outputs: [ProvenanceFileDescriptor.file(url: reportURL, format: .json, role: .output)],
        exitStatus: 0,
        wallTimeSeconds: 0.1,
        startedAt: startedAt,
        completedAt: completedAt
    )
    let envelope = try ProvenanceRunBuilder(
        workflowName: "lungfish fastq qc-summary",
        workflowVersion: WorkflowRun.currentAppVersion,
        toolName: "lungfish fastq qc-summary",
        toolVersion: WorkflowRun.currentAppVersion
    )
    .argv(argv)
    .options(
        explicit: ["output": .string(reportURL.path)],
        defaults: [:],
        resolved: ["output": .string(reportURL.path)]
    )
    .runtime(ProvenanceRuntimeIdentity())
    .step(step)
    .complete(exitStatus: 0, startedAt: startedAt, endedAt: completedAt)

    try ProvenanceWriter(signingProvider: nil).write(
        envelope,
        toSidecar: ProvenanceRecorder.fileSidecarURL(for: reportURL)
    )
}
