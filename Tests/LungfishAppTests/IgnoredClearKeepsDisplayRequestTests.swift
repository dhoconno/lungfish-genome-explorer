// IgnoredClearKeepsDisplayRequestTests.swift - A clear that is ignored keeps the display request of the item shown
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W3B-1 of backlog zero wave 3, PROGRESS-GATE-NIL-AFTER-IGNORED-CLEAR. While a child viewer shows, a clear of the
// sidebar selection that nobody asked for is ignored, and the viewer keeps showing its item. `sidebarDidSelectItem`
// dropped the display request before its debounce, though, so the request stayed nil. A run's overlay lines show only
// while the request equals the one the run started with (GitHub issue 38), so the lines of a run on that item never
// showed again.

import AppKit
import XCTest
@testable import LungfishApp
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class IgnoredClearKeepsDisplayRequestTests: XCTestCase {
    private var root: URL!
    private var split: MainSplitViewController?

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "ignored-clear")
    }

    override func tearDown() async throws {
        split = nil
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    func testAnIgnoredClearKeepsTheDisplayRequestOfTheChildViewerShown() async throws {
        let batch = try TwoSampleKraken2Batch(in: root)
        let result = try ClassificationResult.load(from: batch.sampleADirectory)
        let split = MainSplitViewController()
        split.loadViewIfNeeded()
        self.split = split
        let shown = split.contentSelectionIdentity(url: batch.sampleADirectory, kind: "classificationResult")
        split.beginDisplayRequest(identity: shown)
        split.viewerController.displayTaxonomyResult(result)
        XCTAssertTrue(split.hasActiveSidebarChildViewport, "the taxonomy viewer is a child viewer")

        // A programmatic clear: the split has no window, so no person asked for it.
        split.sidebarDidSelectItem(nil)
        let debounce = try XCTUnwrap(split.selectionDebounceWorkItem)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            debounce.notify(queue: .main) { continuation.resume() }
        }

        XCTAssertNotNil(split.viewerController.taxonomyViewController, "the ignored clear left the child viewer up")
        XCTAssertEqual(
            split.activeContentSelectionIdentity, shown,
            "an ignored clear dropped the display request of the item the viewer still shows"
        )
    }
}
