// FASTQDrawerStepFieldEditKeptTests.swift - Text still being typed in a FASTQ drawer field outlives close, Quit and refresh
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// backlog-zero lane DRW (FASTQ-DRAWER-STEP-FIELD-EDIT-LOST, probe PR-8 row 1). The drawer's keep step ended only an edit
// in a table cell. A primer field and a Demux step field are text fields, and their text reaches the drawer only when
// the edit ends. So text still being typed in one when the window closed, the app quit or the drawer refreshed was lost,
// and no sheet said so. Each case types into the field's own field editor, as a person does, with no Return or Tab.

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
