// FASTQDatasetPrimerTrimRunUncommittedPrimerTests.swift - The dashboard's Run starts no primer trim with an old primer
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// backlog-zero lane DRW2 (DRW backlog 2, BIO-B bind 5), a probe. The dashboard keeps a copy of the drawer's primer-trim
// settings, made when the dataset opens or the drawer saves, not while a primer is typed. Two reviews read its Run as a
// primer-trim run that takes that copy, so a primer still being typed in the drawer, with no Return, would be lost and the
// run would trim with the old one without saying so (S1). This test types a new primer as a person does and clicks the
// dashboard's Run. It pins that no run starts, so none can carry the old primer. If the dashboard ever offers primer
// trimming again, this test fails here and the run must take the primer still being typed.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class FASTQDatasetPrimerTrimRunUncommittedPrimerTests: XCTestCase {
    private var root: URL!

    /// The primer the dataset's saved drawer settings hold before the person types.
    private let oldPrimer = "GGGGTTTTCCCC"
    /// The primer the person types into the drawer's 5'/R1 Primer field, with neither Return nor Tab.
    private let typedPrimer = "ACGTACGTACGT"

    override func setUp() async throws {
        try await super.setUp()
        try requireNoPendingAnnotationEditsForTest()
        OperationCenter.useTemporaryFailureReportsForTesting()
        root = try TestTempDirectory.make(prefix: "fastq-dataset-primer-trim-run-uncommitted")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    func testTheDashboardRunStartsNoRunWithTheOldPrimerWhileANewOneIsBeingTyped() async throws {
        let (window, viewer) = try await projectWindowWithTheDrawerOpen()
        let drawer = try XCTUnwrap(viewer.fastqMetadataDrawerView, "the drawer did not open")
        let dashboard = try XCTUnwrap(viewer.fastqDatasetController, "the dataset's dashboard did not open")
        XCTAssertEqual(dashboard.currentPrimerTrimConfiguration?.forwardSequence, oldPrimer,
                       "Precondition: the dashboard holds the saved primer when the dataset opens")

        // The person clicks in the drawer's 5'/R1 Primer field and types, and presses neither Return nor Tab.
        drawer.selectPrimerTrimTab()
        let field = try XCTUnwrap(Self.field(after: "5'/R1 Primer:", in: drawer), "the Primer Trim tab has no 5'/R1 Primer field")
        XCTAssertFalse(field.isHiddenOrHasHiddenAncestor, "Precondition: the 5'/R1 Primer field is on screen")
        XCTAssertTrue(window.makeFirstResponder(field), "Precondition: the 5'/R1 Primer field took the focus")
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the field did not start an edit")
        editor.insertText(typedPrimer, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        XCTAssertTrue((editor.delegate as? NSTextField) === field, "Precondition: the primer is still being typed in the field")
        XCTAssertEqual(dashboard.currentPrimerTrimConfiguration?.forwardSequence, oldPrimer,
                       "Precondition: the dashboard's copy still holds the old primer, the state the review feared")

        // Every run the dashboard's Run can start leaves through one of these two, which open the operations dialog.
        var launchedTools: [FASTQOperationToolID] = []
        var launchedCategories: [FASTQOperationCategoryID] = []
        dashboard.onLaunchFASTQOperationTool = { launchedTools.append($0) }
        dashboard.onLaunchFASTQOperationCategory = { launchedCategories.append($0) }

        // The person clicks the dashboard's Run. Its action is also sent directly, so a Run that is not enabled is
        // still asked what it would start.
        let run = try XCTUnwrap(Self.views(in: dashboard.view).compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString("runOperationClicked:") }, "the dashboard has no Run button")
        run.performClick(nil)
        let action = try XCTUnwrap(run.action)
        NSApp.sendAction(action, to: run.target, from: run)

        XCTAssertEqual(launchedTools, [], "the dashboard's Run started a run while a primer was still being typed in the drawer, "
                           + "and that run may take the old primer \(oldPrimer)")
        XCTAssertEqual(launchedCategories, [], "the dashboard's Run started a run while a primer was still being typed in "
                           + "the drawer, and that run may take the old primer \(oldPrimer)")

        // The Run starts no primer trim because the dashboard offers none: its parameter bar never shows the primer-trim
        // line that names the drawer's settings.
        let lines = Self.views(in: dashboard.view).compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertFalse(lines.contains("Primer trim drawer configured."),
                       "the dashboard offers a primer-trim Run, which must take the primer still being typed in the drawer")
        XCTAssertFalse(lines.contains("Configure PCR primer trimming in the bottom drawer."),
                       "the dashboard offers a primer-trim Run, which must take the primer still being typed in the drawer")
    }

    // MARK: - Fixture

    /// A project window of a fresh app delegate, on screen and key, showing a FASTQ dataset whose saved drawer settings
    /// hold `oldPrimer`, with its drawer open. Its window state goes to the test's own folder.
    private func projectWindowWithTheDrawerOpen() async throws -> (NSWindow, ViewerViewController) {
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
        let saved = FASTQPrimerTrimConfiguration(source: .literal, forwardSequence: oldPrimer)
        var persisted = FASTQMetadataStore.load(for: fastq) ?? PersistedFASTQMetadata()
        persisted.demultiplexMetadata = FASTQDemultiplexMetadata(
            primerTrimConfigJSON: String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        )
        try FASTQMetadataStore.write(persisted, for: fastq)

        let opened = viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: fastq
        )
        XCTAssertTrue(opened, "the dashboard of \(fastq.lastPathComponent) did not open")
        viewer.toggleFASTQMetadataDrawer()
        return (window, viewer)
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
