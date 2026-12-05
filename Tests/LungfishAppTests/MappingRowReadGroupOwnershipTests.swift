// MappingRowReadGroupOwnershipTests.swift - A mapping row owns its read groups, and the Inspector's words say so
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// READ-GROUPS-BLOCK-ECHO-CLEARS-ROW (S3). A click on a mapping row gives the embedded viewer that row's own read groups
// without the Inspector knowing. The Inspector's read-style block sent its own group list with any later change of the
// block once that list differed from the one it last sent, and Reset View writes the block's list without sending it.
// A colour mode change after Reset View, or the block's echo one pass after it, therefore replaced the row's groups with
// the block's list. The block now sends its list only when the person changes the list.

import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO

@MainActor
final class MappingRowReadGroupOwnershipTests: XCTestCase {
    nonisolated(unsafe) private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mapping_row_read_groups_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    /// The groups the embedded viewer filters by, taken as the viewer takes them: a payload with no read group key leaves
    /// them as they are (`ViewerViewController.applyReadDisplaySettings`).
    private final class ViewerGroups {
        var groups: Set<String> = []
        func take(_ payload: [AnyHashable: Any]) {
            if let groups = payload[NotificationUserInfoKey.selectedReadGroups] as? Set<String> { self.groups = groups }
        }
    }

    func testAColourModeChangeAfterResetViewLeavesTheFocusedRowsOwnGroups() throws {
        let inspector = InspectorViewController()
        _ = inspector.view
        let bundle = try makeReferenceBundle()
        let block = inspector.readStyleSectionViewModel
        // The block holds a pick from an earlier visit, which the same bundle keeps across a selection.
        block.resetConfidenceUnlessSameBundle(at: bundle.url)
        block.selectedReadGroups = ["RG-B"]
        let viewer = ViewerGroups()
        inspector.updateMappingAlignmentSection(from: bundle) { viewer.take($0) }
        XCTAssertEqual(viewer.groups, ["RG-B"], "the first payload gives the viewer the block's pick")

        viewer.groups = ["RG-A"] // a click on the row gives the viewer the row's own groups (`displaySelectedContig`)
        // Reset View returns the block to every group, the declared default, and sends the viewer the row's own groups
        // itself (`resetConsensusDepthAndReadGroups`).
        block.selectedReadGroups = []
        block.readColorMode = try XCTUnwrap(ReadColorMode.allCases.first { $0 != block.readColorMode })
        block.onSettingsChanged?() // the colour mode picker's `.onChange`
        XCTAssertEqual(viewer.groups, ["RG-A"], "the block's list replaced the focused row's own read groups")
    }

    /// The person's change of the list still reaches the viewer, once, and a later change of the block leaves it.
    func testThePersonsChangeOfTheListReachesTheViewerOnce() throws {
        let inspector = InspectorViewController()
        _ = inspector.view
        let block = inspector.readStyleSectionViewModel
        var payloads: [[AnyHashable: Any]] = []
        inspector.updateMappingAlignmentSection(from: try makeReferenceBundle()) { payloads.append($0) }

        block.selectedReadGroups = ["RG-B"]
        block.personChangedReadGroups() // the read group list's toggle
        XCTAssertEqual(payloads.last?[NotificationUserInfoKey.selectedReadGroups] as? Set<String>, ["RG-B"])

        block.readColorMode = try XCTUnwrap(ReadColorMode.allCases.first { $0 != block.readColorMode })
        block.onSettingsChanged?()
        XCTAssertNil(payloads.last?[NotificationUserInfoKey.selectedReadGroups], "a colour mode change sent the list again")
    }

    // MAPPING-ROW-FOCUS-PICKER-READS-ALL (S3). While a mapping row is focused the viewer shows the row's track, but the
    // Visible Alignment picker read All Alignments, so choosing All Alignments set the same value, the setter that ends
    // the focus never ran, and nothing gave the way back to the aggregate view.

    func testThePickerReadsTheFocusedRowsTrackAndAllAlignmentsEndsTheFocus() throws {
        let inspector = InspectorViewController()
        _ = inspector.view
        let block = inspector.readStyleSectionViewModel
        var payloads: [[AnyHashable: Any]] = []
        inspector.updateMappingAlignmentSection(from: try makeReferenceBundle()) { payloads.append($0) }
        block.configureVisibleAlignmentTracks([
            AlignmentFilterTrackOption(id: "t1", name: "Sample A"),
            AlignmentFilterTrackOption(id: "t2", name: "Sample B"),
        ])
        var calls = 0
        let send = block.onSettingsChanged
        block.onSettingsChanged = { calls += 1; send?() }

        block.focusedRowTrackID = "t2" // a click on the row (`onFocusedRowTrackChanged`)
        XCTAssertEqual(block.visibleAlignmentPickerSelection, "t2", "the picker reads All Alignments while the viewer shows the row's track")

        block.visibleAlignmentPickerSelection = ReadStyleSectionViewModel.allAlignmentsSelectionID
        XCTAssertNil(block.focusedRowTrackID, "choosing All Alignments left the row focused")
        XCTAssertNil(block.selectedVisibleAlignmentTrackID)
        XCTAssertEqual(calls, 1, "choosing All Alignments sends the settings once")
        XCTAssertEqual(
            payloads.last?[NotificationUserInfoKey.visibleAlignmentTrackID] as? String, "",
            "All Alignments never reached the viewport, which kept showing the row's track"
        )
    }

    func testThePickerReadsAllAlignmentsWhenTheFocusedTrackIsNotListed() {
        let block = ReadStyleSectionViewModel()
        block.configureVisibleAlignmentTracks([AlignmentFilterTrackOption(id: "t1", name: "Sample A")])
        block.focusedRowTrackID = "t9"
        XCTAssertEqual(block.visibleAlignmentPickerSelection, ReadStyleSectionViewModel.allAlignmentsSelectionID)
    }

    // MAPPING-ROW-FOCUS-READ-GROUPS-ALL-CHECKED (S3). While a mapping row is focused the read group list shows every group
    // checked though the viewer shows only the row's groups. A line under the list says so, with no new state.

    func testALineUnderTheReadGroupListNamesTheFocusedRowsTrack() {
        let block = ReadStyleSectionViewModel()
        block.configureVisibleAlignmentTracks([
            AlignmentFilterTrackOption(id: "t1", name: "Sample A"),
            AlignmentFilterTrackOption(id: "t2", name: "Sample B"),
        ])
        XCTAssertNil(block.focusedRowReadGroupsNote, "no row is focused, so no line shows")
        block.focusedRowTrackID = "t2"
        XCTAssertEqual(
            block.focusedRowReadGroupsNote,
            "The viewer shows only the read groups of Sample B, the track of the selected row. Choose All Alignments to show every group."
        )
    }

    private func makeReferenceBundle() throws -> ReferenceBundle {
        let bundleURL = tempDir.appendingPathComponent("fixture.lungfishref", isDirectory: true)
        let genomeURL = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genomeURL, withIntermediateDirectories: true)
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Fixture",
            identifier: "org.test.fixture",
            source: SourceInfo(organism: "Test organism", assembly: "fixture"),
            genome: GenomeInfo(
                path: "genome/sequence.fa.gz",
                indexPath: "genome/sequence.fa.gz.fai",
                gzipIndexPath: "genome/sequence.fa.gz.gzi",
                totalLength: 100,
                chromosomes: [
                    ChromosomeInfo(name: "chr1", length: 100, offset: 0, lineBases: 80, lineWidth: 81)
                ]
            ),
            annotations: []
        )
        try manifest.save(to: bundleURL)
        return ReferenceBundle(url: bundleURL, manifest: manifest)
    }

    func testAllAlignmentsCarriesTheBlocksReadGroups() throws {
        let inspector = InspectorViewController()
        _ = inspector.view
        let block = inspector.readStyleSectionViewModel
        var payloads: [[AnyHashable: Any]] = []
        inspector.updateMappingAlignmentSection(from: try makeReferenceBundle()) { payloads.append($0) }
        block.configureVisibleAlignmentTracks([
            AlignmentFilterTrackOption(id: "t1", name: "Sample A"),
            AlignmentFilterTrackOption(id: "t2", name: "Sample B"),
        ])
        block.selectedReadGroups = ["RG-A"]
        block.personChangedReadGroups()
        block.focusedRowTrackID = "t2"
        block.visibleAlignmentPickerSelection = ReadStyleSectionViewModel.allAlignmentsSelectionID
        XCTAssertEqual(
            payloads.last?[NotificationUserInfoKey.selectedReadGroups] as? Set<String>, ["RG-A"],
            "All Alignments cleared the viewer's groups while the list still shows a group unchecked"
        )
    }
}
