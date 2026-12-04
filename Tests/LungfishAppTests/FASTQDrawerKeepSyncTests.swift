// FASTQDrawerKeepSyncTests.swift - Writing a drawer's settings sets the dashboard's primer-trim settings only for its own dataset
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X14-4, row FASTQ-DRAWER-KEEP-SYNCS-CONTROLLER (S4). `writeFASTQDrawerMetadata` ended by syncing the
// drawer's primer-trim settings to the dashboard's controller. On the leave route the write goes to the dataset the person
// left, and the viewer has already moved to the next one, so the sync set the next dataset's settings from the drawer that
// was leaving. The sync now runs only when the written dataset is the one the dashboard shows.

import XCTest
@testable import LungfishApp
@testable import LungfishIO
import LungfishTestSupport

@MainActor
final class FASTQDrawerKeepSyncTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "fastq-drawer-keep-sync")
    }

    override func tearDown() async throws {
        if let root { TestTempDirectory.cleanup(root) }
        root = nil
        try await super.tearDown()
    }

    /// The settings the dashboard of the dataset shown follows. The drawer holds none, since its sidecar has none.
    private let shown = FASTQPrimerTrimConfiguration(source: .literal, forwardSequence: "ACGTACGT")

    private func fastq(named name: String) async throws -> URL {
        let (_, fastq) = try await RoutingSafetyNetFixtures.fastqBundle(in: root.appendingPathComponent(name, isDirectory: true))
        return fastq
    }

    private func openDrawer(on fastq: URL, in viewer: ViewerViewController) throws -> FASTQDatasetViewController {
        let opened = viewer.displayFASTQDataset(
            statistics: .countsOnlyFixture(readCount: 4, baseCount: 400), records: [], fastqURL: fastq
        )
        XCTAssertTrue(opened, "the dashboard of \(fastq.lastPathComponent) did not open")
        viewer.toggleFASTQMetadataDrawer()
        XCTAssertNotNil(viewer.fastqMetadataDrawerView, "the drawer did not open")
        return try XCTUnwrap(viewer.fastqDatasetController, "the dashboard has no controller")
    }

    /// The leave route: the viewer is on the second dataset, whose dashboard follows its own settings, and the drawer that
    /// still holds the first writes its edit to the first. The second dataset's settings stay as they were.
    func testWritingTheDatasetJustLeftLeavesThePrimerTrimSettingsOfTheDatasetNowShown() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let first = try await fastq(named: "First")
        let second = try await fastq(named: "Second")
        let controller = try openDrawer(on: first, in: viewer)
        controller.currentPrimerTrimConfiguration = shown
        viewer.currentFASTQDatasetURL = second

        try viewer.writeFASTQDrawerMetadata(FASTQDemultiplexMetadata(sampleAssignments: []), to: first)

        XCTAssertEqual(
            controller.currentPrimerTrimConfiguration, shown,
            "the write for the dataset just left set the primer-trim settings of the dataset now shown from the leaving drawer"
        )
    }

    /// The Save route is unchanged: the written dataset is the one shown, so its dashboard follows the drawer.
    func testWritingTheDatasetShownStillSyncsItsDashboardFromTheDrawer() async throws {
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        let viewer = harness.split.viewerController!
        let first = try await fastq(named: "First")
        let controller = try openDrawer(on: first, in: viewer)
        controller.currentPrimerTrimConfiguration = shown

        try viewer.writeFASTQDrawerMetadata(FASTQDemultiplexMetadata(sampleAssignments: []), to: first)

        XCTAssertNil(controller.currentPrimerTrimConfiguration, "a Save no longer syncs the dashboard from the drawer")
    }
}
