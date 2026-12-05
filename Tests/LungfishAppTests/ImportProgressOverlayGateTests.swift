// ImportProgressOverlayGateTests.swift - An import's overlay draws only over the item it belongs to
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W3B-1 of backlog zero wave 3, PROGRESS-OVERLAY-NON-CLASSIFIER-OVERDRAW. GitHub issue 38 showed a classifier
// run's lines on the viewer's overlay only while the viewport still showed what it showed as the run started. An
// import's lines and its end had no such gate. A VCF import's lines drew over the item the person had moved to, and
// over the reference viewer the overlay takes its clicks (ProgressOverlayViewTests). The end of a FASTQ import hid the
// overlay of the item shown by then, which that item's own load had put up.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishKit
import LungfishTestSupport

@MainActor
final class ImportProgressOverlayGateTests: XCTestCase {
    private var root: URL!
    private var rowsBefore: Set<UUID> = []

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "import-overlay-gate")
        OperationCenter.useTemporaryFailureReportsForTesting()
        rowsBefore = Set(OperationCenter.shared.items.map(\.id))
    }

    override func tearDown() async throws {
        for item in OperationCenter.shared.items where !rowsBefore.contains(item.id) {
            OperationCenter.shared.clearItem(id: item.id)
        }
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    // MARK: - Row 1, PROGRESS-OVERLAY-NON-CLASSIFIER-OVERDRAW

    /// The person moves to another item as a VCF import starts. No line of the import shows over that item.
    func testAVCFImportsLinesDoNotShowOverAnotherItem() async throws {
        let (split, window) = makeSplit()
        defer { close(window, split) }
        let project = try makeProject()
        split.sidebarController.openProject(at: project)
        let vcf = try writeVCF()
        split.beginDisplayRequest(identity: identity(of: "A", in: project, split))
        let shows = OverlayShows(split.viewerController.progressOverlay)

        split.loadVCFFilesInBackground(urls: [vcf])
        let asked = await waitUntil(budget: .lookup) { window.attachedSheet != nil }
        XCTAssertTrue(asked, "the VCF import never asked for its bundle's name")
        guard let sheet = window.attachedSheet else { return }
        // The import has started from item A. The person selects item B, then names the bundle.
        split.beginDisplayRequest(identity: identity(of: "B", in: project, split))
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)

        let manifest = project.appendingPathComponent("variants.lungfishref/manifest.json")
        let made = await waitUntil(budget: .lookup) { FileManager.default.fileExists(atPath: manifest.path) }
        XCTAssertTrue(made, "the VCF import never wrote its bundle")
        await flushMainQueue()
        XCTAssertEqual(shows.messages, [], "a VCF import that started on another item drew its lines over item B")
    }

    /// The FASTQ import, the ONT directory import and the Fluidigm and PacBio splits send every overlay line and end
    /// through the one gate, `AppDelegate.updateRunOverlay`. Only their start lines call the viewer directly.
    func testFASTQImportOverlayLinesAndEndsGoThroughTheGate() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LungfishApp/Views/MainWindow/MainSplitViewController+FASTQImport.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(source.contains("hideProgress()"), "a FASTQ import end hides the overlay with no gate")
        XCTAssertFalse(source.contains("viewerController?.showProgress("), "a FASTQ import line shows on the overlay with no gate")
        XCTAssertTrue(source.contains("AppDelegate.updateRunOverlay("), "the FASTQ import no longer goes through the gate")
    }

    // MARK: - Helpers

    /// Every message the overlay showed, in order, read as each one shows.
    private final class OverlayShows: @unchecked Sendable {
        private(set) var messages: [String] = []
        private var observation: NSKeyValueObservation?

        @MainActor
        init(_ overlay: ProgressOverlayView) {
            observation = overlay.observe(\.isHidden, options: [.new]) { [weak self] view, change in
                guard change.newValue == false else { return }
                MainActor.assumeIsolated { self?.messages.append(view.message) }
            }
        }
    }

    private func identity(of name: String, in project: URL, _ split: MainSplitViewController) -> ContentSelectionIdentity {
        split.contentSelectionIdentity(url: project.appendingPathComponent("\(name).lungfishref"), kind: "referenceBundle")
    }

    private func makeProject() throws -> URL {
        let project = root.appendingPathComponent("Gate.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        return project
    }

    /// A VCF on a contig no reference inference matches, so the import fetches nothing.
    private func writeVCF() throws -> URL {
        let url = root.appendingPathComponent("variants.vcf")
        try """
        ##fileformat=VCFv4.2
        ##contig=<ID=seqA,length=1000>
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO
        seqA\t10\t.\tA\tG\t50\tPASS\t.
        seqA\t20\t.\tC\tT\t50\tPASS\t.

        """.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A split view controller in a window that is never ordered front, so a sheet has a window to attach to.
    private func makeSplit() -> (MainSplitViewController, NSWindow) {
        let controller = MainSplitViewController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.titled, .resizable, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.layoutIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        return (controller, window)
    }

    private func close(_ window: NSWindow, _ split: MainSplitViewController) {
        split.bundleOpenTask?.cancel()
        split.sidebarController.closeProject()
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        window.contentViewController = nil
        window.close()
    }

    /// Runs every block the main queue holds now.
    private func flushMainQueue() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
