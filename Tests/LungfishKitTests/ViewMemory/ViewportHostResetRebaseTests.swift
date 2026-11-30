// ViewportHostResetRebaseTests.swift - Reset View reads the new start after the adopter announces its view (VIEWPORTHOST-REBASE-READS-BEFORE-ANNOUNCE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishKit

private final class RebaseStandInController: NSViewController {
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    }
}

/// A surface that finishes part of its view in `announceViewMemory()`, as the RNA-seq surface finishes its restore there.
@MainActor
private final class AnnounceFinishesViewSurface: ViewMemoryAdopting {
    struct Input {
        let url: URL
    }

    static let kind = SurfaceKind.view(SurfaceViewID(rawValue: "announce-finishes-view"))

    let viewController: NSViewController = RebaseStandInController()
    let surfaceKind = AnnounceFinishesViewSurface.kind
    var viewMemoryItem: ViewMemoryItem?
    var viewMemoryDataKey: String? = "data-1"
    var viewMemoryLoadIsPending = false
    var viewMemoryHandle: ViewMemoryHandle<ViewMemoryTestView>?
    var filter = ""
    /// The filter the announce sets, nil while the announce changes nothing.
    var filterSetAtAnnounce: String?

    func load(input: Any, token: AsyncRequestToken<SurfaceRequest>) async throws {
        let input = try expectInput(input, as: Input.self)
        viewMemoryItem = ViewMemoryItem.read(at: input.url)
    }

    func captureViewMemory() -> ViewMemoryTestView {
        ViewMemoryTestView(filter: filter, selection: [])
    }

    func restoreViewMemory(_ state: ViewMemoryTestView, dataChanged: Bool) -> ViewMemoryLoss {
        filter = state.filter
        return []
    }

    func announceViewMemory() {
        if let filterSetAtAnnounce { filter = filterSetAtAnnounce }
    }
}

@MainActor
final class ViewportHostResetRebaseTests: XCTestCase {
    func testResetKeepsNoStartThatIsNotTheViewTheAdopterShowsAfterItsAnnounce() throws {
        let fixture = try ViewMemoryFixture()
        defer { fixture.cleanup() }
        let store = fixture.store()
        store.loadProject(at: fixture.project)
        let registry = SurfaceRegistry()
        registry.register(AnnounceFinishesViewSurface.kind) { AnnounceFinishesViewSurface() }
        let parent = RebaseStandInController()
        _ = parent.view
        let host = ViewportHost(registry: registry, containerView: parent.view, parentController: parent,
                                viewMemoryStore: store)
        host.show(kind: AnnounceFinishesViewSurface.kind, input: AnnounceFinishesViewSurface.Input(url: fixture.bundle))
        let surface = try XCTUnwrap(host.activeViewport as? AnnounceFinishesViewSurface)

        surface.filter = "typed by a person"
        surface.filterSetAtAnnounce = "finished in the announce"
        XCTAssertTrue(host.viewMemoryDiffersFromStart, "a changed view turns Reset View on")

        host.resetViewMemory()

        XCTAssertEqual(surface.filter, "finished in the announce", "the announce ran after the restore")
        XCTAssertFalse(host.viewMemoryDiffersFromStart,
                       "the view the person sees after Reset View is the start, so Reset View is off")
    }
}
