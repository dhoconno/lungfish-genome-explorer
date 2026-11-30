// ContainerRowClearsViewerTests.swift - A folder, project or group row clears the viewer (lane W11-8)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// AFFECTED-STRIP-GONE-ON-FOLDER and TREE-NODE-PICK-AFTER-CONTAINER-ROW. One container row returned early from
// `displayContent(for:)` and left the item before on screen. A result's strip follows the Inspector's notice, so its
// numbers stayed without their note, and a tree stayed on screen while its picks no longer reached the Inspector. A
// selection of containers only already cleared the viewer. One container row now clears it with the same call.
//
// The rows open in a real window as the sidebar opens them once its debounce ends (`ViewSwitchWindowHarness.select`).

import AppKit
import LungfishTestSupport
import XCTest
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishKit
import LungfishNaoMgsUI
import LungfishPhylogeneticsUI
import LungfishWorkflow

@MainActor
final class ContainerRowClearsViewerTests: XCTestCase {
    private var root: URL!
    private var hostDefaults: HostDefaultsRestorer!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "ContainerRowClears")
        // The NAO-MGS result view saves its column layout to the runner's defaults under the result's path.
        hostDefaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
    }

    override func tearDown() async throws {
        hostDefaults.restore()
        TestTempDirectory.cleanup(root)
        try await super.tearDown()
    }

    /// AFFECTED-STRIP-GONE-ON-FOLDER. An affected NAO-MGS result shows its strip, and its folder then leaves an empty
    /// viewer with no strip, while the Inspector still names the folder. A return shows the result again.
    func testAFolderAfterAnAffectedNaoMgsResultLeavesAnEmptyViewerWithNoStrip() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let result = try await buildRow(of: "NAO-MGS")
        harness.select(result)
        let shown = await waitUntil(budget: .lookup) { self.naoMgsIsShown(harness) }
        XCTAssertTrue(shown, "the NAO-MGS result never opened")
        let rows = AffectedResults.rows(forAppVersion: "Lungfish 2026.10.28 (11807)", kind: .naoMgs)
        XCTAssertFalse(rows.isEmpty, "build 11807 has no NAO-MGS row to show")
        // The Inspector's notice for an affected build, and the sidebar's notice naming the folder, as each arrives.
        viewer.showAffectedResultsStrip(rows: rows)
        XCTAssertNotNil(AffectedResultsStrip.strip(in: viewer.view), "the affected result shows no strip")
        let folder = SidebarItem(
            title: "Analyses", type: .folder, url: try XCTUnwrap(result.url).deletingLastPathComponent()
        )
        harness.split.inspectorController.viewModel.selectedItem = folder.title

        // No turn of the run loop until the reads, so no late notice of the Inspector can move the strip.
        harness.select(folder)

        XCTAssertEqual(viewer.contentMode, .empty, "the folder left the NAO-MGS result on screen")
        XCTAssertNil(AffectedResultsStrip.strip(in: viewer.view), "the folder shows a strip")
        XCTAssertNil(viewer.installedSurface, "the folder left a result surface installed")
        XCTAssertFalse(viewer.children.contains { $0 is NaoMgsResultViewController }, "the folder left the NAO-MGS viewer")
        XCTAssertEqual(viewer.statusBar.positionLabel.stringValue, "No sequence selected")
        XCTAssertEqual(harness.split.inspectorController.viewModel.selectedItem, "Analyses",
                       "the Inspector no longer names the folder")

        harness.select(result)
        let back = await waitUntil(budget: .lookup) { self.naoMgsIsShown(harness) }
        XCTAssertTrue(back, "the NAO-MGS result did not open again after its folder")
    }

    /// TREE-NODE-PICK-AFTER-CONTAINER-ROW. After a tree, a folder, project or group row leaves no tree on screen, so
    /// no pick a person makes there is lost.
    func testAContainerRowAfterATreeLeavesNoTreeController() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let tree = try await buildRow(of: "Tree")
        let folderURL = try XCTUnwrap(tree.url).deletingLastPathComponent()
        let containers = [
            SidebarItem(title: "Trees", type: .folder, url: folderURL),
            SidebarItem(title: "Project", type: .project, url: folderURL),
            SidebarItem(title: "Analyses", type: .group),
        ]
        for container in containers {
            harness.select(tree)
            let shown = await waitUntil(budget: .lookup) { viewer.phylogeneticTreeViewController != nil }
            XCTAssertTrue(shown, "the tree never opened before the \(container.type) row")

            harness.select(container)

            XCTAssertNil(viewer.phylogeneticTreeViewController, "the \(container.type) row left the tree controller")
            XCTAssertFalse(viewer.children.contains { $0 is PhylogeneticTreeViewController },
                           "the \(container.type) row left the tree a child")
            XCTAssertEqual(viewer.contentMode, .empty, "the \(container.type) row left content on screen")
        }
    }

    // MARK: - Helpers

    private func naoMgsIsShown(_ harness: ViewSwitchWindowHarness) -> Bool {
        harness.split.viewerController.installedSurface?.surfaceKind == .analysis(.naomgs)
            && harness.split.inspectorController.viewModel.documentSectionViewModel.naoMgsManifest != nil
    }

    private func buildRow(of name: String) async throws -> SidebarItem {
        let kind = try XCTUnwrap(ViewSwitchKinds.all.first { $0.name == name }, "the matrix has no kind \(name)")
        let row = try XCTUnwrap(ViewSwitchKinds.row(of: kind), "\(name) names no routing row")
        let kindRoot = try SafetyNetFiles.makeDirectory(
            root.appendingPathComponent(kind.folder + "-" + UUID().uuidString, isDirectory: true)
        )
        return try await row.build(RoutingRowContext(root: kindRoot, paths: SafetyNetPathRenderer(root: kindRoot))).item
    }
}
