// InspectorResultRouteClearTests.swift - A result route takes the reference bundle's track actions out of the Inspector
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// INSPECTOR-CLEAR-LEAVES-CAPABILITIES. A result route starts with `clearBatchOperationDetails` or
// `updateBatchOperationDetails`, which took the bundle's Organism and Assembly rows out but left its track capabilities
// and its alignment track rows, so a Kraken2 run that finished over a reference bundle kept that bundle's track actions
// in the Inspector. Each case shows a bundle with one alignment track, then runs the step of the CLI route that points
// the Summary at the result (`AppDelegate.showKraken2OperationDetails`) or a result route's details.

import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishTestSupport

@MainActor
final class InspectorResultRouteClearTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = try TestTempDirectory.make(prefix: "InspectorResultRouteClear")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
        try super.tearDownWithError()
    }

    /// A finished Kraken2 run whose result has no details to show (the clear branch of `showKraken2OperationDetails`).
    func testACLIResultWithNoDetailsTakesTheBundlesTrackActionsOut() throws {
        let inspector = try inspectorShowingABundleWithOneAlignmentTrack()

        AppDelegate.showKraken2OperationDetails(ofResultAt: nil, in: inspector)

        assertNoBundleTrackActions(in: inspector, "a result with no details")
    }

    /// A finished Kraken2 run whose sidecar names its configuration (the details branch of
    /// `showKraken2OperationDetails`), as every result route that shows its run's details does.
    func testAResultWithDetailsTakesTheBundlesTrackActionsOut() throws {
        let inspector = try inspectorShowingABundleWithOneAlignmentTrack()

        inspector.updateBatchOperationDetails(
            tool: "Kraken2", parameters: ["Database": "Viral"], timestamp: nil, sourceSamples: [])

        assertNoBundleTrackActions(in: inspector, "a result with details")
        XCTAssertEqual(inspector.viewModel.documentSectionViewModel.batchOperationTool, "Kraken2")
    }

    private func assertNoBundleTrackActions(
        in inspector: InspectorViewController, _ route: String, line: UInt = #line
    ) {
        let summary = inspector.viewModel.documentSectionViewModel
        XCTAssertNil(summary.referenceTrackCapabilities, "\(route) keeps the bundle's track capabilities", line: line)
        XCTAssertEqual(
            summary.alignmentTrackRows.map(\.id), [], "\(route) keeps the bundle's alignment track rows", line: line)
        XCTAssertNil(summary.selectVisibleAlignmentTrack, "\(route) keeps the bundle's track picker", line: line)
        XCTAssertNil(summary.removeDerivedAlignmentTrack, "\(route) keeps the bundle's track removal", line: line)
    }

    /// An Inspector showing a reference bundle with one alignment track, as the reference route leaves it.
    private func inspectorShowingABundleWithOneAlignmentTrack() throws -> InspectorViewController {
        let inspector = InspectorViewController()
        _ = inspector.view
        let bundleURL = root.appendingPathComponent("fixture.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(
            at: bundleURL.appendingPathComponent("genome", isDirectory: true), withIntermediateDirectories: true)
        let manifest = BundleManifest(
            name: "Fixture",
            identifier: "org.test.fixture",
            source: SourceInfo(organism: "Test organism", assembly: "fixture"),
            genome: GenomeInfo(
                path: "genome/sequence.fa.gz",
                indexPath: "genome/sequence.fa.gz.fai",
                gzipIndexPath: "genome/sequence.fa.gz.gzi",
                totalLength: 100,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 100, offset: 0, lineBases: 80, lineWidth: 81)]
            ),
            alignments: [AlignmentTrackInfo(
                id: "reads", name: "Reads", sourcePath: "alignments/reads.bam", indexPath: "alignments/reads.bam.bai")]
        )
        try manifest.save(to: bundleURL)
        inspector.updateReferenceBundleTrackSections(from: ReferenceBundle(url: bundleURL, manifest: manifest)) { _ in }
        let summary = inspector.viewModel.documentSectionViewModel
        XCTAssertNotNil(summary.referenceTrackCapabilities, "the bundle's route sets its track capabilities")
        XCTAssertEqual(summary.alignmentTrackRows.map(\.id), ["reads"], "the bundle's route lists its alignment track")
        XCTAssertNotNil(summary.removeDerivedAlignmentTrack, "the bundle's route wires its track removal")
        return inspector
    }
}
