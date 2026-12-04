// ViewSwitchViewStateDrivers+ResetViewFilters.swift - Reset View returns the filters the viewer does not keep, on a
// genotype result and on a mapping result (VS-RESET-LEAVES-FILTERS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The rule at the top of ViewSwitchViewStateDrivers+ResetViewDefaults.swift: anything Reset View returns to its default
// turns the item on, and anything a person sets that the item does not return is a filter the counts keep. A genotype
// result's row and sample filter texts, its diagnostic-alleles switch and its ancillary and included loci, and a mapping
// result's consensus minimum depth and read group filter, were left at the person's value, and none of them enabled
// the item. Each change below goes through the setter or the viewer path a person's change takes.

import AppKit
import LungfishCore
import XCTest
@testable import LungfishApp
@testable import LungfishGenotypeUI
@testable import LungfishKit
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    /// Each genotype filter the viewer does not keep turns View > Reset View on while it differs from its default, and
    /// Reset View returns it and turns the item off again.
    func testResetViewReturnsEachGenotypeFilterTheViewerDoesNotKeep() async throws {
        let driver = GenotypeViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!
        let display = inspector.viewModel.genotypeResultDisplaySectionViewModel
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "a first visit shows its starting view")

        let changes: [(name: String, change: () -> Void, isDefault: () -> Bool)] = [
            ("row filter text", { display.setMatrixRowFilterText("Mamu") }, { display.displayState.matrixRowFilterText.isEmpty }),
            ("sample filter text", { display.setMatrixSampleFilterText("MMU") }, { display.displayState.matrixSampleFilterText.isEmpty }),
            ("diagnostic alleles only", { display.setDiagnosticAllelesOnly(true) }, { !display.displayState.diagnosticAllelesOnly }),
            ("ancillary loci", { display.setShowsAncillaryLoci(true) }, { !display.displayState.showsAncillaryLoci }),
            ("included loci", { display.setIncludedLoci(["Mamu-A1"]) }, { display.displayState.includedLoci == nil }),
        ]
        for (name, change, isDefault) in changes {
            change()
            XCTAssertTrue(inspector.openViewDiffersFromItsStart, "the \(name) enables View > Reset View")
            chooseResetView(in: harness)
            XCTAssertTrue(isDefault(), "Reset View returns the \(name) to its default")
            XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item after the \(name)")
        }
    }

    /// The consensus minimum depth and the read group filter of a mapping result turn View > Reset View on while they
    /// differ from their defaults, and Reset View returns them in the Inspector's block and in the viewer.
    func testResetViewReturnsTheMappingConsensusDepthAndReadGroups() async throws {
        let driver = ReferenceViewStateDriver(route: .mapping)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!
        let reads = inspector.viewModel.readStyleSectionViewModel
        let viewport = try XCTUnwrap((harness.split.viewerController.installedSurface as? ReferenceBundleSurface)?.controller)
        let viewerView = try XCTUnwrap(viewport.embeddedViewerController.viewerView)
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "a first visit shows its starting view")
        let startDepth = reads.consensusMinDepth

        reads.consensusMinDepth = startDepth + 12
        viewport.applyEmbeddedReadDisplaySettings([NotificationUserInfoKey.consensusMinDepth: Int(reads.consensusMinDepth)])
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "the consensus minimum depth enables View > Reset View")
        chooseResetView(in: harness)
        XCTAssertEqual(reads.consensusMinDepth, startDepth, "Reset View returns the block's consensus minimum depth")
        XCTAssertEqual(viewerView.consensusMinDepthSetting, Int(startDepth), "Reset View returns the viewer's consensus minimum depth")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item after the depth")

        reads.selectedReadGroups = ["RG-A"]
        viewport.applyEmbeddedReadDisplaySettings([NotificationUserInfoKey.selectedReadGroups: Set(["RG-A"])])
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "the read group filter enables View > Reset View")
        chooseResetView(in: harness)
        XCTAssertTrue(reads.selectedReadGroups.isEmpty, "Reset View returns the block to every read group")
        XCTAssertTrue(viewerView.selectedReadGroupsSetting.isEmpty, "Reset View returns the viewer to every read group")
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "Reset View disables the item after the read groups")
    }

    /// The groups a click on a sample's row gave the viewer are the viewer's own default (VS B4), and the block's empty
    /// set only means no pick. Reset View, which is on for any reason, leaves them while the person picked none
    /// (review B1).
    func testResetViewKeepsTheSelectedRowsOwnReadGroups() async throws {
        let driver = ReferenceViewStateDriver(route: .mapping)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!
        let viewport = try XCTUnwrap((harness.split.viewerController.installedSurface as? ReferenceBundleSurface)?.controller)
        let viewerView = try XCTUnwrap(viewport.embeddedViewerController.viewerView)

        viewport.applyEmbeddedReadDisplaySettings([NotificationUserInfoKey.selectedReadGroups: Set(["RG-ROW"])]) // what a row click does
        XCTAssertTrue(inspector.viewModel.readStyleSectionViewModel.selectedReadGroups.isEmpty, "the person picked no group")
        let annotations = inspector.viewModel.annotationSectionViewModel
        annotations.filterText = "x" // another reason Reset View is on
        annotations.notifyFilterChanged()
        XCTAssertTrue(inspector.openViewDiffersFromItsStart, "the annotation filter enables View > Reset View")
        chooseResetView(in: harness)
        XCTAssertEqual(viewerView.selectedReadGroupsSetting, ["RG-ROW"], "Reset View leaves the groups the selected row set")
    }

    /// An RNA-seq result shows the `genomics` mode but no alignment block, and the block keeps its depth settings across a
    /// selection, so a depth set on an earlier mapping result must not turn Reset View on there, where nothing resets it
    /// (review SF2).
    func testResetViewIsOffOnAnRNASeqResultWhileTheBlockCarriesADepth() async throws {
        let driver = RNASeqViewStateDriver()
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await show(fixture, in: harness, driver: driver)
        let inspector = harness.split.inspectorController!
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "a first visit shows its starting view")

        inspector.viewModel.readStyleSectionViewModel.consensusMinDepth = 20
        XCTAssertFalse(inspector.openViewDiffersFromItsStart, "a depth the result has no block for does not enable View > Reset View")
    }
}
