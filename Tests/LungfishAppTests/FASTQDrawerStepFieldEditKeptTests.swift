// FASTQDrawerStepFieldEditKeptTests.swift - Text still being typed in a FASTQ drawer field outlives close, Quit and refresh
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// backlog-zero lane DRW (FASTQ-DRAWER-STEP-FIELD-EDIT-LOST, probe PR-8 row 1). The drawer's keep step ended only an edit
// in a table cell. A primer field and a Demux step field are text fields, and their text reaches the drawer only when
// the edit ends. So text still being typed in one when the window closed, the app quit or the drawer refreshed was lost,
// and no sheet said so. Each case types into the field's own field editor, as a person does, with no Return or Tab.
// The lane's review added Save (SF2) and the drawer's Demultiplex... and Detect buttons (SF1), which read the drawer's
// step at the click.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class FASTQDrawerStepFieldEditKeptTests: XCTestCase {
    private var root: URL!
    /// The steps a hosted drawer asked this test, its delegate, to scout.
    private var scoutedSteps: [DemultiplexStep] = []

    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-step-field-edit-kept")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    // MARK: - Primer Trim tab, the 5'/R1 Primer field

    func testClosingTheWindowKeepsAPrimerStillBeingTyped() async throws {
        try await assertTextStillBeingTypedIsKept(in: .forwardPrimer, route: .close)
    }

    func testQuitKeepsAPrimerStillBeingTyped() async throws {
        try await assertTextStillBeingTypedIsKept(in: .forwardPrimer, route: .quit)
    }

    func testARefreshOfTheDrawerKeepsAPrimerStillBeingTyped() async throws {
        try await assertTextStillBeingTypedIsKept(in: .forwardPrimer, route: .refresh)
    }

    // MARK: - Demux tab, Advanced, the step's Min Overlap field

    func testClosingTheWindowKeepsADemuxStepValueStillBeingTyped() async throws {
        try await assertTextStillBeingTypedIsKept(in: .demuxMinimumOverlap, route: .close)
    }

    func testQuitKeepsADemuxStepValueStillBeingTyped() async throws {
        try await assertTextStillBeingTypedIsKept(in: .demuxMinimumOverlap, route: .quit)
    }

    func testARefreshOfTheDrawerKeepsADemuxStepValueStillBeingTyped() async throws {
        try await assertTextStillBeingTypedIsKept(in: .demuxMinimumOverlap, route: .refresh)
    }

    // MARK: - Save (review SF2)

    func testSaveKeepsAPrimerStillBeingTyped() async throws {
        try await assertTextStillBeingTypedIsKept(in: .forwardPrimer, route: .save)
    }

    func testSaveKeepsADemuxStepValueStillBeingTyped() async throws {
        try await assertTextStillBeingTypedIsKept(in: .demuxMinimumOverlap, route: .save)
    }

    // MARK: - The drawer's own buttons (review SF1)

    /// Demultiplex... opens Demultiplex Barcodes with the drawer's plan, which must hold a step value still being typed.
    /// The dialog takes the step's Min Overlap from the plan and does not show it.
    func testDemultiplexHandsOnADemuxStepValueStillBeingTyped() throws {
        let (drawer, window) = hostedDrawer()
        try startTyping("7", in: try demuxMinimumOverlapField(in: drawer), of: window)
        var handedOn: [DemultiplexPlan] = []
        drawer.onDemultiplex = { plan, _ in handedOn.append(plan) }

        try XCTUnwrap(Self.button(sending: "stepDemultiplexClicked:", in: drawer), "the Demux tab has no Demultiplex\u{2026} button")
            .performClick(nil)

        XCTAssertEqual(handedOn.count, 1, "Demultiplex\u{2026} handed on no plan")
        XCTAssertEqual(handedOn.first?.steps.first?.minimumOverlap, 7,
                       "Demultiplex\u{2026} handed on the plan without the value still being typed in Min Overlap")
    }

    /// Detect scouts with the drawer's step, which must hold a value still being typed.
    func testDetectScoutsWithADemuxStepValueStillBeingTyped() throws {
        let (drawer, window) = hostedDrawer()
        try startTyping("7", in: try demuxMinimumOverlapField(in: drawer), of: window)

        try XCTUnwrap(Self.button(sending: "stepScoutClicked:", in: drawer), "the Demux tab has no Detect button").performClick(nil)

        XCTAssertEqual(scoutedSteps.count, 1, "Detect asked for no scout")
        XCTAssertEqual(scoutedSteps.first?.minimumOverlap, 7, "Detect scouted without the value still being typed in Min Overlap")
    }

    // MARK: - The scene

    private enum Field: String {
        case forwardPrimer = "5'/R1 Primer"
        case demuxMinimumOverlap = "Min Overlap"
    }

    private enum Route: String {
        /// The close button or Cmd-W.
        case close = "closing the window"
        /// Cmd-Q.
        case quit = "Quit"
        /// The selected dataset shown again, which loads the drawer anew.
        case refresh = "a refresh of the drawer"
        /// The drawer's Save button.
        case save = "Save"
    }

    private func assertTextStillBeingTypedIsKept(
        in kind: Field, route: Route, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let (delegate, window, viewer, fastq) = try await projectWindowWithTheDrawerOpen()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open", file: file, line: line)
        let field: NSTextField
        let typed: String
        switch kind {
        case .forwardPrimer:
            drawer.selectPrimerTrimTab()
            field = try XCTUnwrap(Self.field(after: "5'/R1 Primer:", in: drawer), "the Primer Trim tab has no 5'/R1 Primer field",
                                  file: file, line: line)
            typed = "ACGTACGT"
        case .demuxMinimumOverlap:
            drawer.selectDemuxTab()
            let advanced = try XCTUnwrap(
                Self.views(in: drawer).compactMap { $0 as? NSButton }
                    .first { $0.accessibilityLabel() == "Show advanced demultiplexing options" },
                "the Demux tab has no Advanced check box", file: file, line: line
            )
            if advanced.state == .off { advanced.performClick(nil) }
            field = try XCTUnwrap(
                Self.views(in: drawer).compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "Minimum overlap" },
                "the Demux tab has no Min Overlap field", file: file, line: line
            )
            typed = "7"
        }
        XCTAssertFalse(field.isHiddenOrHasHiddenAncestor, "Precondition: the \(kind.rawValue) field is on screen", file: file, line: line)

        // The person clicks in the field and types, and presses neither Return nor Tab.
        XCTAssertTrue(window.makeFirstResponder(field), "Precondition: the \(kind.rawValue) field took the focus", file: file, line: line)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the field did not start an edit", file: file, line: line)
        editor.insertText(typed, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        XCTAssertTrue((editor.delegate as? NSTextField) === field, "Precondition: the text is still being typed in the field",
                      file: file, line: line)
        XCTAssertNotEqual(kept(kind, for: fastq), typed, "Precondition: the typed text is not saved yet", file: file, line: line)

        // A sheet for an edit that was not saved would be the other right answer, but this folder can be written.
        var sheets: [String] = []
        let presentBeforeClose = ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose
        let presentOnSelect = ViewerViewController.presentUnkeptFASTQDrawerEdit
        ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = { alert, _, close in
            sheets.append(alert.messageText)
            close()
        }
        ViewerViewController.presentUnkeptFASTQDrawerEdit = { alert, _ in sheets.append(alert.messageText) }
        defer {
            ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose = presentBeforeClose
            ViewerViewController.presentUnkeptFASTQDrawerEdit = presentOnSelect
        }

        switch route {
        case .close:
            window.performClose(nil)
            XCTAssertFalse(window.isVisible, "the close did not go on", file: file, line: line)
        case .quit:
            var replies: [Bool] = []
            XCTAssertEqual(delegate.testingApplicationShouldTerminate { replies.append($0) }, .terminateNow,
                           "Quit was held", file: file, line: line)
        case .refresh:
            viewer.refreshFASTQMetadataDrawerContent()
        case .save:
            try XCTUnwrap(Self.button(sending: "saveClicked:", in: drawer), "the drawer has no Save button", file: file, line: line)
                .performClick(nil)
        }

        XCTAssertEqual(kept(kind, for: fastq), typed,
                       "\(route.rawValue) lost the text still being typed in the \(kind.rawValue) field, with no sheet "
                           + "(sheets shown: \(sheets))", file: file, line: line)
        XCTAssertEqual(sheets, [], "a sheet showed for an edit in a folder that can be written", file: file, line: line)
        if route == .refresh {
            XCTAssertEqual(field.stringValue, typed, "the refreshed drawer does not show the typed text", file: file, line: line)
        }
    }

    /// What the dataset's sidecar holds for the field.
    private func kept(_ kind: Field, for fastq: URL) -> String? {
        let metadata = FASTQMetadataStore.load(for: fastq)?.demultiplexMetadata
        switch kind {
        case .forwardPrimer:
            guard let json = metadata?.primerTrimConfigJSON else { return nil }
            return (try? JSONDecoder().decode(FASTQPrimerTrimConfiguration.self, from: Data(json.utf8)))?.forwardSequence
        case .demuxMinimumOverlap:
            guard let json = metadata?.demuxPlanJSON else { return nil }
            return (try? JSONDecoder().decode(DemultiplexPlan.self, from: Data(json.utf8)))?.steps.first.map { "\($0.minimumOverlap)" }
        }
    }

    // MARK: - Fixture

    /// A project window of a fresh app delegate, on screen and key, showing a FASTQ dataset with a saved sample row and
    /// its drawer open. Its window state goes to the test's own folder.
    private func projectWindowWithTheDrawerOpen() async throws -> (AppDelegate, NSWindow, ViewerViewController, URL) {
        let delegate = AppDelegate()
        delegate.projectWindowStateStore = ProjectWindowStateStore(stateURL: root.appendingPathComponent("windows.json"))
        let controller = delegate.createAndShowMainWindow()
        let window = try XCTUnwrap(controller.window, "the project window is gone")
        window.setFrameAutosaveName("")
        window.toolbar?.autosavesConfiguration = false
        window.animationBehavior = .none
        window.isReleasedWhenClosed = false
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            controller.close()
        }
        window.makeKeyAndOrderFront(nil)
        let viewer = try XCTUnwrap(controller.mainSplitViewController?.viewerController, "the project window has no viewer")

        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent("First", isDirectory: true))
        var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = FASTQDemultiplexMetadata(sampleAssignments: [
            FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
        ])
        try FASTQMetadataStore.write(persisted, for: fastq)

        let opened = viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: fastq
        )
        XCTAssertTrue(opened, "the dashboard of \(fastq.lastPathComponent) did not open")
        viewer.toggleFASTQMetadataDrawer()
        return (delegate, window, viewer, fastq)
    }

    /// The drawer alone in a window, with this test as its delegate and one saved sample row. It names a dataset that is
    /// never read, since a drawer with none takes no edit in its Demux fields (backlog-zero W5-8).
    private func hostedDrawer() -> (FASTQMetadataDrawerView, NSWindow) {
        let drawer = FASTQMetadataDrawerView(delegate: self)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1237, height: 420), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = drawer
        let neverRead = FileManager.default.temporaryDirectory.appendingPathComponent("drw-hosted-never-read.fastq")
        drawer.configure(fastqURL: neverRead, metadata: FASTQDemultiplexMetadata(sampleAssignments: [
            FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
        ]))
        window.makeKeyAndOrderFront(nil)
        drawer.layoutSubtreeIfNeeded()
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }
        return (drawer, window)
    }

    /// The Demux tab with Advanced on, and its step's Min Overlap field.
    private func demuxMinimumOverlapField(in drawer: FASTQMetadataDrawerView) throws -> NSTextField {
        drawer.selectDemuxTab()
        let advanced = try XCTUnwrap(
            Self.views(in: drawer).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Show advanced demultiplexing options" },
            "the Demux tab has no Advanced check box"
        )
        if advanced.state == .off { advanced.performClick(nil) }
        return try XCTUnwrap(
            Self.views(in: drawer).compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == "Minimum overlap" },
            "the Demux tab has no Min Overlap field"
        )
    }

    /// The person clicks in the field and types, and presses neither Return nor Tab.
    private func startTyping(_ text: String, in field: NSTextField, of window: NSWindow) throws {
        XCTAssertTrue(window.makeFirstResponder(field), "Precondition: the field took the focus")
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the field did not start an edit")
        editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        XCTAssertTrue((editor.delegate as? NSTextField) === field, "Precondition: the text is still being typed in the field")
    }

    private static func button(sending action: String, in drawer: NSView) -> NSButton? {
        views(in: drawer).compactMap { $0 as? NSButton }.first { $0.action == NSSelectorFromString(action) }
    }

    private static func views(in view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { views(in: $0) }
    }

    /// The editable field whose leading edge is pinned to the trailing edge of the label that reads `labelText`.
    private static func field(after labelText: String, in drawer: NSView) -> NSTextField? {
        let label = views(in: drawer).compactMap { $0 as? NSTextField }.first { !$0.isEditable && $0.stringValue == labelText }
        guard let label, let container = label.superview else { return nil }
        return container.constraints.lazy.compactMap { constraint -> NSTextField? in
            guard constraint.secondItem === label, constraint.firstAttribute == .leading,
                  constraint.secondAttribute == .trailing,
                  let field = constraint.firstItem as? NSTextField, field.isEditable else { return nil }
            return field
        }.first
    }
}

/// The hosted drawer's delegate, so Detect hands its step to the test and starts no scout.
extension FASTQDrawerStepFieldEditKeptTests: FASTQMetadataDrawerViewDelegate {
    func fastqMetadataDrawerViewDidSave(_ drawer: FASTQMetadataDrawerView, fastqURL: URL?, metadata: FASTQDemultiplexMetadata) {}

    func fastqMetadataDrawerViewDidRequestScout(_ drawer: FASTQMetadataDrawerView, step: DemultiplexStep) {
        scoutedSteps.append(step)
    }
}
