// NaoMgsResetViewRefitTests.swift - Reset View fits the NAO-MGS detail content to its pane, as the first layout does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishIO
import LungfishKit
import LungfishTestSupport
@testable import LungfishNaoMgsUI

/// Reset View puts the divider where the first layout puts it (VS-RESET-NAOMGS), and the first layout then fits the
/// detail content to the width of its pane. The W12-3 review (SF1) feared the reset left that fit out, since the
/// surface passes the coordinator no `afterApply`. It does not, because the coordinator's resize handler calls
/// `afterResize` whether or not the first position is set, and `setPosition` sends it, so this test is green at the
/// base. It moves the divider as a person does, resets to the view the viewer started with, and reads the content's
/// width against its pane's before any layout pass. A later change that drops the handler's refit turns it red.
@MainActor
final class NaoMgsResetViewRefitTests: XCTestCase {
    private static let checkBudget = WaitBudget.lookup

    func testResetViewFitsTheDetailContentToItsPaneAsTheFirstLayoutDoes() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NaoMgsResetViewRefit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hits = [
            NaoMgsResultViewControllerSmokeTests.makeNaoMgsHit(
                sample: "sample-A", seqId: "read-one", taxId: 111, subjectSeqId: "NC_ONE00001.1", subjectTitle: "First virus"
            ),
            NaoMgsResultViewControllerSmokeTests.makeNaoMgsHit(
                sample: "sample-A", seqId: "read-two", taxId: 222, subjectSeqId: "NC_TWO00002.1", subjectTitle: "Second virus"
            ),
        ]
        let database = try NaoMgsDatabase.create(at: folder.appendingPathComponent("hits.sqlite"), hits: hits)
        let manifest = NaoMgsManifest(
            sampleName: "sample-A", sourceFilePath: "/tmp/naomgs.tsv", hitCount: 2, taxonCount: 2,
            topTaxon: "First virus", topTaxonId: 111
        )

        let kind = SurfaceKind.analysis(.naomgs)
        let parent = NSViewController()
        parent.view = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        let registry = SurfaceRegistry()
        registry.register(kind, factory: NaoMgsSurface.factory())
        let host = ViewportHost(registry: registry, containerView: parent.view, parentController: parent)
        let window = NSWindow(contentRect: parent.view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = parent.view
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }

        let controller = NaoMgsResultViewController()
        isolateLayouts(controller)
        host.show(kind: kind, input: controller)
        controller.configure(database: database, manifest: manifest, bundleURL: folder)
        let surface = try XCTUnwrap(host.activeViewport as? NaoMgsSurface)
        let table = controller.testTaxonomyTableView
        XCTAssertTrue(
            waitUntilOnRunLoop(budget: Self.checkBudget) { table.numberOfRows >= 2 },
            "the taxonomy table lists the two taxa"
        )
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let split = controller.testSplitView
        let content = controller.testDetailContentView
        let clip = controller.testDetailScrollView.contentView
        XCTAssertTrue(
            waitUntilOnRunLoop(budget: Self.checkBudget) {
                controller.splitCoordinator.didSetInitialSplitPosition && clip.bounds.width > 0
                    && abs(content.frame.width - clip.bounds.width) < 1
            },
            "the first layout places the divider and fits the detail content to its pane"
        )
        let placed = split.arrangedSubviews[0].frame.width
        let start = surface.captureViewMemory()

        split.setPosition(placed + 150, ofDividerAt: 0)
        XCTAssertGreaterThan(abs(split.arrangedSubviews[0].frame.width - placed), 10, "the divider did not move")
        XCTAssertEqual(
            content.frame.width, clip.bounds.width, accuracy: 1,
            "the resize handler fits the detail content to the pane a moved divider leaves"
        )

        _ = surface.restoreViewMemory(start, dataChanged: false)

        XCTAssertEqual(split.arrangedSubviews[0].frame.width, placed, accuracy: 2, "the reset puts the divider back")
        XCTAssertEqual(
            content.frame.width, clip.bounds.width, accuracy: 1,
            "the detail content keeps the width of the pane before the reset"
        )
    }
}
