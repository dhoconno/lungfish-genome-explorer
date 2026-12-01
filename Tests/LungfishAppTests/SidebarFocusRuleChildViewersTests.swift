// SidebarFocusRuleChildViewersTests.swift - The sidebar's focus rule covers the NAO-MGS and tree surfaces
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X8-3 of backlog zero wave 2 (SIDEBAR-FOCUS-RULE-MISSES-NAOMGS-TREE). While a child viewer is shown, a single
// folder selection nobody asked for (a focus shift, a refresh) is refused, so the sidebar never names one result over
// another's rows. The rule listed six child viewers, and a NAO-MGS result or a tree shown in the viewer was not one.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishNaoMgsUI
import LungfishTestSupport

@MainActor
final class SidebarFocusRuleChildViewersTests: XCTestCase {
    private var root: URL!
    private var retained: MainSplitViewController?

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "SidebarFocusRule")
    }

    override func tearDown() async throws {
        retained = nil
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    private func makeSplit() -> MainSplitViewController {
        let split = MainSplitViewController()
        split.loadViewIfNeeded()
        retained = split
        return split
    }

    /// One folder row, as a refresh or a focus shift can select it with nobody asking.
    private func folderRow() -> [SidebarItem] {
        [SidebarItem(title: "Reads", type: .folder, url: root.appendingPathComponent("Reads", isDirectory: true))]
    }

    func testAnUnaskedFolderSelectionIsRefusedWhileANaoMgsResultShows() throws {
        let split = makeSplit()
        XCTAssertTrue(split.sidebarShouldAcceptSelection(folderRow(), explicit: false), "nothing shows, so the rule takes it")
        let folder = root.appendingPathComponent("naomgs-result", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try split.viewerController.displayNaoMgsResult(NaoMgsResultViewController.keepingViewMemory(of: folder))
        XCTAssertTrue(split.hasActiveSidebarChildViewport, "a NAO-MGS result is a child viewer")
        XCTAssertFalse(
            split.sidebarShouldAcceptSelection(folderRow(), explicit: false),
            "an unasked folder selection was taken while a NAO-MGS result shows")
        XCTAssertTrue(
            split.sidebarShouldAcceptSelection(folderRow(), explicit: true), "an explicit selection is still taken")
    }

    func testAnUnaskedFolderSelectionIsRefusedWhileATreeShows() throws {
        let split = makeSplit()
        let source = root.appendingPathComponent("tree.nwk")
        try "((A:0.1,B:0.2)90:0.3,C:0.4);\n".write(to: source, atomically: true, encoding: .utf8)
        let bundle = root.appendingPathComponent("tree.lungfishtree", isDirectory: true)
        _ = try PhylogeneticTreeBundleImporter.importTree(from: source, to: bundle)
        try split.viewerController.displayPhylogeneticTreeBundle(at: bundle)
        XCTAssertNotNil(split.viewerController.phylogeneticTreeViewController, "the tree shows")
        XCTAssertTrue(split.hasActiveSidebarChildViewport, "a tree is a child viewer")
        XCTAssertFalse(
            split.sidebarShouldAcceptSelection(folderRow(), explicit: false),
            "an unasked folder selection was taken while a tree shows")
        XCTAssertTrue(
            split.sidebarShouldAcceptSelection(folderRow(), explicit: true), "an explicit selection is still taken")
    }
}
