// SPDX-License-Identifier: MIT
import AppKit
import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishApp

extension PangenomeRouteTests {
    /// Pair with testWholeGenomeGBZProject. Two transcript-specific exons share
    /// a symbol, strand and a complete genomic span. The second must stay distinct.
    func testLinearReferenceSharedExon() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["LUNGFISH_PAN_GBZ_EXISTING"], environment["LUNGFISH_PAN_GBZ_GENES"] == "1" else {
            throw XCTSkip("Supply the public HPRC project with the complete chromosome 6 annotation bundle.")
        }
        _ = NSApplication.shared
        let project = URL(fileURLWithPath: path, isDirectory: true)
        let reference = project.appendingPathComponent("Imports/GRCh38.lungfishref")
        let delegate = makeAppDelegateWithTemporaryState()
        defer {
            for controller in delegate.testingMainWindowControllers {
                controller.mainSplitViewController?.sidebarController.closeProject()
                controller.projectSession.closeProject()
                controller.close()
            }
        }
        XCTAssertTrue(delegate.openDocument(at: project))
        let controller = try XCTUnwrap(delegate.mainWindowController)
        await delegate.testingWaitForProjectOpen(in: controller)
        let split = try XCTUnwrap(controller.mainSplitViewController)
        let sidebar = try XCTUnwrap(split.sidebarController)
        let window = try XCTUnwrap(controller.window)
        window.appearance = NSAppearance(named: .aqua)
        window.setContentSize(NSSize(width: 1650, height: 940))
        window.makeKeyAndOrderFront(nil)
        await sidebar.reloadFromFilesystemAsync(notifyUnchangedSelectionRefresh: false)?.value
        XCTAssertTrue(sidebar.selectItem(forURL: reference, explicit: true))
        let loaded = await LungfishTestSupport.waitUntil(timeout: .seconds(45)) {
            guard let viewer = split.activeFullSequenceViewerController else { return false }
            return viewer.referenceFrame != nil && viewer.annotationSearchIndex != nil
        }
        XCTAssertTrue(loaded)
        let viewer = try XCTUnwrap(split.activeFullSequenceViewerController)
        XCTAssertTrue(delegate.canNavigateToGene(viewerController: viewer))
        delegate.showFeatureSearch(in: viewer)
        let drawer = try XCTUnwrap(viewer.annotationDrawerView)
        XCTAssertTrue(viewer.isAnnotationDrawerOpen)
        for (id, parent) in [
            ("exon:ENST00000396634.5:3", "ENST00000396634.5"),
            ("exon:ENST00000706892.1:2", "ENST00000706892.1")
        ] {
            drawer.clearAnnotationSelection()
            drawer.annotationFilterField.stringValue = "feature_id=" + id
            drawer.filterFieldChanged(drawer.annotationFilterField)
            let exact = await LungfishTestSupport.waitUntil(timeout: .seconds(15)) {
                drawer.displayedAnnotations.count == 1 && drawer.displayedAnnotations.first?.attributes?["ID"] == id
            }
            XCTAssertTrue(exact, id)
            guard exact else { return }
            drawer.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            let selected = try XCTUnwrap(viewer.viewerView.selectedAnnotation)
            XCTAssertEqual(selected.start, 29_942_403)
            XCTAssertEqual(selected.end, 29_942_626)
            XCTAssertEqual(selected.qualifier("ID"), id)
            XCTAssertEqual(selected.qualifier("Parent"), parent)
            XCTAssertEqual(selected.qualifier("annotation_db_row_id"), drawer.displayedAnnotations[0].annotationRowId.map(String.init))
        }
        if let directory = environment["LUNGFISH_PAN_PROJECT_SHOTS"] {
            try await capture(window, at: URL(fileURLWithPath: directory).appendingPathComponent("shared-exon-linear.png"))
        }
    }
}
