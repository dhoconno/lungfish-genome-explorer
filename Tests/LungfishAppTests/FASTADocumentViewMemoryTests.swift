// FASTADocumentViewMemoryTests.swift - A FASTA file opened outside a bundle reopens at the locus and zoom the person left
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X11-3 of backlog zero wave 2 (VS-DATA-DOC, tsv:234). A single-record FASTA file shown by `displayDocument` has no
// bundle, so its visit began nothing and `keepViewMemory` kept nothing: the locus and zoom the person left were gone at
// the next open. They keep under the file's own key, as a bundle's do (VS B2), and restore after the store's read lands,
// only while the view is as the open left it (VS A2). Every store lives under a `TestTempDirectory`.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishKit
import LungfishTestSupport

@MainActor
final class FASTADocumentViewMemoryTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "FASTADocumentViewMemory")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// Open a file, move and zoom, show another file and come back: the locus and the zoom both hold.
    func testAFastaFileReopensAtTheLocusAndZoomThePersonLeft() async throws {
        let (viewer, store, close) = try makeViewer()
        defer { close() }
        let first = try document("first.fa", sequence: "chrA")
        let other = try document("other.fa", sequence: "chrB")

        viewer.displayDocument(first)
        let opened = await waitUntil(budget: .lookup) { viewer.viewMemoryIsSettled }
        XCTAssertTrue(opened, "the first visit's read landed")
        let frame = try XCTUnwrap(viewer.referenceFrame)
        frame.pan(by: 12_000)
        frame.zoom(by: 4)
        let left = (start: frame.start, end: frame.end)
        XCTAssertGreaterThan(left.start, 0, "the person moved")
        XCTAssertLessThan(left.end - left.start, 10_000, "the person zoomed in")

        viewer.displayDocument(other)
        viewer.displayDocument(first)
        let back = await waitUntil(budget: .lookup) { viewer.viewMemoryIsSettled }
        XCTAssertTrue(back, "the second visit's restore ran")
        let returned = try XCTUnwrap(viewer.referenceFrame)
        XCTAssertEqual(returned.chromosome, "chrA")
        XCTAssertEqual(returned.start, left.start, accuracy: 1, "the locus holds")
        XCTAssertEqual(returned.end - returned.start, left.end - left.start, accuracy: 1, "the zoom holds")
        store.flushSynchronously()
    }

    /// A file left as it opened keeps nothing, so it reopens as it opened (VS S3).
    func testAFastaFileLeftAsItOpenedReopensAsItOpened() async throws {
        let (viewer, store, close) = try makeViewer()
        defer { close() }
        let first = try document("first.fa", sequence: "chrA")
        let other = try document("other.fa", sequence: "chrB")

        viewer.displayDocument(first)
        let opened = await waitUntil(budget: .lookup) { viewer.viewMemoryIsSettled }
        XCTAssertTrue(opened, "the first visit's read landed")
        let opening = try XCTUnwrap(viewer.referenceFrame)
        let (start, end) = (opening.start, opening.end)

        viewer.displayDocument(other)
        viewer.displayDocument(first)
        let back = await waitUntil(budget: .lookup) { viewer.viewMemoryIsSettled }
        XCTAssertTrue(back, "the second visit's restore ran")
        let returned = try XCTUnwrap(viewer.referenceFrame)
        XCTAssertEqual(returned.start, start, accuracy: 1)
        XCTAssertEqual(returned.end, end, accuracy: 1)
        store.flushSynchronously()
    }

    /// The close route: a window close keeps the place, and a fresh store over the same folder reads it back, so it holds
    /// across a relaunch (X11-3 SF1). Only the window's close is posted: the terminate notification is left alone, since other
    /// observers in the test host take it too.
    func testAFastaFileIsOnDiskAfterItsWindowCloses() async throws {
        let (viewer, store, close) = try makeViewer()
        defer { close() }
        let first = try document("first.fa", sequence: "chrA")

        viewer.displayDocument(first)
        let opened = await waitUntil(budget: .lookup) { viewer.viewMemoryIsSettled }
        XCTAssertTrue(opened, "the first visit's read landed")
        let frame = try XCTUnwrap(viewer.referenceFrame)
        frame.pan(by: 12_000)
        frame.zoom(by: 4)
        let left = (start: frame.start, end: frame.end)

        NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: viewer.view.window)
        store.flushSynchronously()

        let fresh = ViewMemoryStore(root: root.appendingPathComponent("view-memory", isDirectory: true))
        let read = ReferenceViewerMemoryRead.readDocument(at: first.url, store: fresh)
        guard case .view(let kept, _, _) = read.kept, let locus = kept.locus else {
            return XCTFail("nothing was kept on disk")
        }
        XCTAssertEqual(locus.start, left.start, accuracy: 1, "the locus was written")
        XCTAssertEqual(locus.end - locus.start, left.end - left.start, accuracy: 1, "the zoom was written")
    }

    // MARK: - Helpers

    /// The window's own viewer, with a store under the test's folder.
    private func makeViewer() throws -> (ViewerViewController, ViewMemoryStore, () -> Void) {
        _ = NSApplication.shared
        let delegate = makeAppDelegateWithTemporaryState()
        let controller = MainWindowController()
        delegate.mainWindowController = controller
        delegate.testingSetMainWindowControllers([controller])
        let viewer = try XCTUnwrap(controller.mainSplitViewController?.viewerController)
        let store = ViewMemoryStore(root: root.appendingPathComponent("view-memory", isDirectory: true))
        viewer.viewMemoryStore = store
        return (viewer, store, { controller.close() })
    }

    /// A one-record FASTA file in the test's folder, outside any project, as the loader reads it.
    private func document(_ name: String, sequence: String) throws -> LoadedDocument {
        let bases = String(repeating: "ACGT", count: 10_000)
        let url = root.appendingPathComponent(name)
        try ">\(sequence)\n\(bases)\n".write(to: url, atomically: true, encoding: .utf8)
        let document = LoadedDocument(url: url, type: .fasta)
        document.sequences = [try Sequence(name: sequence, alphabet: .dna, bases: bases)]
        return document
    }
}
