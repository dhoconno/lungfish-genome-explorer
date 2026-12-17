// SPDX-License-Identifier: MIT
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
@testable import LungfishPangenomeUI
import LungfishWorkflow

/// A real project under the routing row's scratch directory. Reading a family
/// matrix never requires a writer lease, including in the no-writes walk.
@MainActor
enum PangenomeRoutingFixture {
    static func make(in root: URL) throws -> URL {
        let project = root.appendingPathComponent("Panel.lungfish", isDirectory: true)
        let file = try ProjectFile.create(at: project, name: "Panel")
        let bundle = try write(in: project, secondFamily: "rare")
        try file.save()
        return bundle
    }

    static func write(in project: URL, secondFamily: String) throws -> URL {
        let source = project.deletingLastPathComponent().appendingPathComponent("Families.Rtab")
        let data = "Gene\ta\tb\nshared\t1\t1\n\(secondFamily)\t0\t1\n"
        try Data(data.utf8).write(to: source)
        return try PangenomeImport.run(source: source, project: project)
    }

    static func bindProject(for item: SidebarItem, on split: MainSplitViewController) throws {
        if let url = item.url, url.pathExtension == "lungfishpan" {
            let project = url.deletingLastPathComponent().deletingLastPathComponent()
            if split.projectSession.projectURL != project {
                try split.projectSession.openProject(at: project, access: .readOnly)
            }
        } else if split.viewerController.installedSurface is PangenomeSurface {
            split.projectSession.closeProject()
            // The matrix calls displayContent directly. As the sidebar does before
            // display, hand the Inspector the new identity on leaving this project.
            split.inspectorController.activeContentSelectionIdentity = split.contentSelectionIdentity(for: item)
        }
    }
}

/// The same live binding as the family grid's minimum core frequency field.
@MainActor
struct PangenomeViewStateDriver: ViewStateDriver {
    let kind = "Pangenome"
    var lineAfterChangedBundle: String? { nil }

    func isShown(in harness: ViewSwitchWindowHarness) -> Bool {
        harness.split.viewerController.installedSurface is PangenomeSurface
            && harness.split.inspectorController.viewModel.pangenome?.isMatrix == true
    }

    func change(in harness: ViewSwitchWindowHarness) async throws {
        let pane = try XCTUnwrap(harness.split.inspectorController.viewModel.pangenome)
        pane.session.threshold = 50
    }

    func read(in harness: ViewSwitchWindowHarness) throws -> [String] {
        let pane = try XCTUnwrap(harness.split.inspectorController.viewModel.pangenome)
        return ["core threshold \(pane.session.threshold)"]
    }

    func changeBundle(of fixture: ViewSwitchFixture) throws {
        let bundle = try XCTUnwrap(fixture.item.url)
        let project = bundle.deletingLastPathComponent().deletingLastPathComponent()
        let original = try PangenomeBundle.read(bundle).digest
        try FileManager.default.removeItem(at: bundle)
        let replacement = try PangenomeRoutingFixture.write(in: project, secondFamily: "alternative")
        XCTAssertEqual(replacement.standardizedFileURL.path, bundle.standardizedFileURL.path)
        XCTAssertNotEqual(try PangenomeBundle.read(replacement).digest, original)
    }

    func readingAfterChangedBundle(changed: [String]) -> [String] { ["core threshold 100"] }
}

extension ViewSwitchViewStateTests {
    func testPangenomeKeepsItsThresholdThroughASwitch() async throws {
        try await assertSwitchAwayAndBack(PangenomeViewStateDriver())
    }

    func testPangenomeDoesNotApplyAnEarlierVisitToAReplacementMatrix() async throws {
        try await assertChangedBundle(PangenomeViewStateDriver())
    }

    func testPangenomeReopensOnlyTheExplicitlySavedThreshold() async throws {
        let driver = PangenomeViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let bundle = try XCTUnwrap(fixture.item.url)
        let root = bundle.deletingLastPathComponent().deletingLastPathComponent()
        do {
            let harness = try ViewSwitchWindowHarness()
            defer { harness.close() }
            try harness.split.projectSession.openProject(at: root)
            try await show(fixture, in: harness, driver: driver)
            let pane = try XCTUnwrap(harness.split.inspectorController.viewModel.pangenome)
            XCTAssertFalse(pane.readOnly)
            try await driver.change(in: harness)
            try pane.document.remember(pane.session, in: root)
            pane.session.threshold = 75
            XCTAssertEqual(try driver.read(in: harness), ["core threshold 75"])
        }
        let reopened = try ViewSwitchWindowHarness()
        defer { reopened.close() }
        try await show(fixture, in: reopened, driver: driver)
        XCTAssertEqual(try driver.read(in: reopened), ["core threshold 50"])
        let inspector = try XCTUnwrap(reopened.split.inspectorController)
        XCTAssertFalse(inspector.openViewDiffersFromItsStart)
        let pane = try XCTUnwrap(inspector.viewModel.pangenome)
        pane.session.threshold = 80
        pane.session.coreOnly = true
        XCTAssertTrue(inspector.openViewDiffersFromItsStart)
        inspector.resetOpenView()
        XCTAssertFalse(inspector.openViewDiffersFromItsStart)
        XCTAssertEqual(pane.session.threshold, 50)
        XCTAssertFalse(pane.session.coreOnly)
    }
}
