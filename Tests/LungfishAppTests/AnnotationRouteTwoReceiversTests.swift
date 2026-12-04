// AnnotationRouteTwoReceiversTests.swift - An annotation request of the window gets one answer and no false alert first (X9-1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishCore
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp

/// ANNOT-ROUTE-FALSE-NO-SEQUENCE-ALERT (tsv:274). The drawer and the Inspector post an annotation request for the
/// window, and every viewer of the window hears it. A reference bundle's sequence is drawn by the viewer that its viewport
/// embeds, while the window's main viewer behind the viewport holds none. The main viewer used to answer first with an
/// alert that the viewer holds no sequence, "so nothing was copied or created", and the embedded viewer then did the
/// task. Each test posts the real request at a main viewer with a reference bundle viewport installed in a window, and
/// reads the window for an alert sheet and for the task's own result.
@MainActor
final class AnnotationRouteTwoReceiversTests: XCTestCase {
    /// A project-window stand-in that owns the scope the request is posted with.
    @MainActor
    private final class ScopeHost: NSWindowController, WindowStateScopeOwner {
        let windowStateScope = WindowStateScope()

        init() {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: true
            )
            window.isReleasedWhenClosed = false
            super.init(window: window)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("ScopeHost is created in code only") }
    }

    private final class DialogCount {
        var opened = 0
    }

    private struct Fixture {
        let host: ScopeHost
        let main: ViewerViewController
        let embedded: ViewerViewController
        let root: URL

        var window: NSWindow { host.window! }
        var scope: WindowStateScope { host.windowStateScope }
    }

    private let annotation = SequenceAnnotation(type: .gene, name: "G1", chromosome: "chr1", start: 10, end: 40)

    /// A main viewer in a window, showing a reference bundle through its viewport, so that the viewport's own viewer holds
    /// the sequence and the main viewer holds none.
    private func makeFixture() async throws -> Fixture {
        let bundleURL = try MappingRoutingFixture.makeReferenceBundle(
            name: "Annotation Route", chromosomes: [.init(name: "chr1", length: 100)]
        )
        let host = ScopeHost()
        let main = ViewerViewController()
        let window = try XCTUnwrap(host.window)
        window.contentViewController = main
        window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
        window.orderFrontRegardless()
        try main.displayBundle(at: bundleURL, mode: .browse)
        let viewport = try XCTUnwrap(main.referenceBundleViewportController)
        let embedded = viewport.testEmbeddedViewerController
        let loaded = await waitUntil(budget: .lookup) { embedded.viewerView.currentReferenceBundle != nil }
        XCTAssertTrue(loaded, "the viewport's own viewer holds the bundle it draws")
        XCTAssertNil(main.viewerView.currentReferenceBundle, "the main viewer behind the viewport holds no sequence")
        return Fixture(host: host, main: main, embedded: embedded, root: bundleURL.deletingLastPathComponent())
    }

    private func close(_ fixture: Fixture) {
        if let sheet = fixture.window.attachedSheet { fixture.window.endSheet(sheet) }
        fixture.window.contentViewController = nil
        fixture.window.close()
        try? FileManager.default.removeItem(at: fixture.root)
    }

    private func post(_ name: Notification.Name, in fixture: Fixture) {
        NotificationCenter.default.post(
            name: name,
            object: nil,
            userInfo: ScopedEventFilter.scopedUserInfo(["annotation": annotation], scope: fixture.scope)
        )
    }

    /// Every line of text on a sheet, so a failure shows the alert's own words.
    private static func words(in sheet: NSWindow?) -> String {
        var found: [String] = []
        func walk(_ view: NSView) {
            if let field = view as? NSTextField, !field.stringValue.isEmpty { found.append(field.stringValue) }
            view.subviews.forEach(walk)
        }
        if let content = sheet?.contentView { walk(content) }
        return found.joined(separator: " / ")
    }

    /// The drawer's Copy as FASTA, which the walk W17O met on build 14772.
    func testCopyAsFASTAFromTheDrawerRaisesNoNoSequenceAlert() async throws {
        let fixture = try await makeFixture()
        defer { close(fixture) }
        let board = NSPasteboard.general
        let kept = board.string(forType: .string)
        defer {
            board.clearContents()
            if let kept { board.setString(kept, forType: .string) }
        }
        board.clearContents()

        post(.copyAnnotationAsFASTARequested, in: fixture)
        await Task.yield()

        XCTAssertNil(
            fixture.window.attachedSheet,
            "the request raised an alert for a task the embedded viewer then does: \(Self.words(in: fixture.window.attachedSheet))"
        )
        XCTAssertEqual(
            board.string(forType: .string)?.contains(String(repeating: "A", count: 30)), true,
            "the viewer that draws the sequence copies it"
        )
    }

    /// The Inspector's Run FASTQ/FASTA Operation, which the walk R17R met on build 14686.
    func testRunFASTAOperationFromTheInspectorRaisesNoNoSequenceAlert() async throws {
        let fixture = try await makeFixture()
        defer { close(fixture) }
        let dialogs = DialogCount()
        fixture.embedded.fastaOperationDialogPresenterForTesting = { _, _, _, _, _ in dialogs.opened += 1 }

        post(.runFASTAOperationOnAnnotationRequested, in: fixture)
        await Task.yield()

        XCTAssertNil(
            fixture.window.attachedSheet,
            "the request raised an alert for a task the embedded viewer then does: \(Self.words(in: fixture.window.attachedSheet))"
        )
        XCTAssertEqual(dialogs.opened, 1, "the viewer that draws the sequence opens the operation dialog once")
    }

    /// The Inspector's Extract Sequence, whose dialog the false alert's sheet kept from opening (the walk of Preview
    /// 2026.11.19).
    func testExtractSequenceFromTheInspectorRaisesNoNoSequenceAlertAndOpensItsDialog() async throws {
        let fixture = try await makeFixture()
        defer { close(fixture) }
        let dialogs = DialogCount()
        fixture.embedded.fastaSequenceExtractionDialogPresenterForTesting = { _, _, _ in dialogs.opened += 1 }

        post(.extractSequenceRequested, in: fixture)
        await Task.yield()

        XCTAssertNil(
            fixture.window.attachedSheet,
            "the request raised an alert for a task the embedded viewer then does: \(Self.words(in: fixture.window.attachedSheet))"
        )
        XCTAssertEqual(dialogs.opened, 1, "the viewer that draws the sequence opens the extraction dialog once")
    }
}
