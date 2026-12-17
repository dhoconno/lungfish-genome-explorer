// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishKit
import LungfishOperations
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishApp

@MainActor
final class PangenomeGeneMenuTests: XCTestCase {
    func testUnannotatedGraphNeverUsesAnEarlierSequenceIndex() async throws {
        _ = NSApplication.shared
        let root = try TestTempDirectory.make(prefix: "PangenomeGeneMenu")
        defer { TestTempDirectory.cleanup(root) }
        let defaults = HostDefaultsRestorer(keysContaining: root.lastPathComponent)
        defer { defaults.restore() }
        let project = root.appendingPathComponent("Example.lungfish", isDirectory: true)
        let input = root.appendingPathComponent("Walk.gfa")
        try Data("S\ta\tAC\nP\tone\ta+\t*\n".utf8).write(to: input)
        let bundle: URL
        do {
            let file = try ProjectFile.create(at: project, name: "Example")
            bundle = try PangenomeImport.run(source: input, project: project)
            try file.save()
        }

        let delegate = makeAppDelegateWithTemporaryState()
        XCTAssertTrue(delegate.openDocument(at: project))
        let controller = try XCTUnwrap(delegate.mainWindowController)
        defer {
            controller.mainSplitViewController?.sidebarController.closeProject()
            controller.projectSession.closeProject()
            controller.close()
        }
        await delegate.testingWaitForProjectOpen(in: controller)
        let split = try XCTUnwrap(controller.mainSplitViewController)
        let viewer = try XCTUnwrap(split.viewerController)
        let sidebar = try XCTUnwrap(split.sidebarController)
        await sidebar.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: false)?.value
        XCTAssertTrue(sidebar.selectItem(forURL: bundle, explicit: true))
        let ready = await LungfishTestSupport.waitUntil(timeout: .seconds(10)) {
            viewer.installedSurface is PangenomeSurface
        }
        XCTAssertTrue(ready)
        // Simulate a previous sequence's index remaining attached under the graph.
        viewer.referenceFrame = ReferenceFrame(chromosome: "chr1", start: 0, end: 10, pixelWidth: 800, sequenceLength: 100)
        viewer.annotationSearchIndex = AnnotationSearchIndex()
        XCTAssertNil(delegate.geneSearchIndex(for: viewer))
        XCTAssertFalse(delegate.canNavigateToGene(viewerController: viewer))
    }
}
