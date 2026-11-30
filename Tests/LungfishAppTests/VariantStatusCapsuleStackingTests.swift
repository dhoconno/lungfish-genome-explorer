// VariantStatusCapsuleStackingTests.swift - The variant track's status capsule sits above the coverage strip's Depth label (ALIGN-LABEL-CAPSULE-OVER-DEPTH)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
import LungfishKit
import LungfishTestSupport

/// Row ALIGN-LABEL-CAPSULE-OVER-DEPTH (tsv:106). Walk of build 14169 (A5): in the read tier's left label column the
/// capsule "All 2863 variants filtered out" drew over the coverage strip's own label "Depth  100% covered".
///
/// A variant track with nothing to show draws only a status capsule at `variantTrackY + 2`, 18 points tall, and the
/// read tier started at `variantTrackY`, so the capsule sat on the strip's label. The strip's label is the legend key
/// at `x + 4` and the words after it, 3 points below the strip's top (`ReadTrackRenderer.drawCoverage`).
@MainActor
final class VariantStatusCapsuleStackingTests: XCTestCase {
    private let chromosome = "chr1"
    private let length = 20_000
    private var retained: ViewerViewController?
    private var root: URL!

    override func setUp() async throws {
        try await super.setUp()
        root = try TestTempDirectory.make(prefix: "VariantStatusCapsule")
    }

    override func tearDown() async throws {
        retained = nil
        TestTempDirectory.cleanup(root)
        root = nil
        try await super.tearDown()
    }

    func testTheCapsuleOfAllVariantsFilteredOutDoesNotMeetTheDepthLabel() throws {
        let viewer = try makeViewer(variantCount: 3, filterAllOut: true)
        let badges = try drawTwice(viewer)

        XCTAssertFalse(badges.isEmpty, "the variant track drew no status capsule, so this test checks nothing")
        let depthLabel = depthLabelFrame(of: viewer)
        for badge in badges {
            XCTAssertFalse(
                badge.intersects(depthLabel),
                "the capsule \(badge) meets the Depth label \(depthLabel), which starts at the read tier's top \(viewer.readTrackY)"
            )
        }
    }

    func testTheCapsuleOfNoVariantsInThisRegionDoesNotMeetTheDepthLabel() throws {
        let viewer = try makeViewer(variantCount: 0, filterAllOut: false)
        let badges = try drawTwice(viewer)

        XCTAssertFalse(badges.isEmpty, "the variant track drew no status capsule, so this test checks nothing")
        let depthLabel = depthLabelFrame(of: viewer)
        for badge in badges {
            XCTAssertFalse(badge.intersects(depthLabel), "the capsule \(badge) meets the Depth label \(depthLabel)")
        }
    }

    /// The reads of a bundle with no variant track still start where its variants would, so the strip does not move.
    func testABundleWithNoVariantTrackKeepsTheReadTierWhereItWas() throws {
        let viewer = try makeViewer(variantCount: 0, filterAllOut: false, withVariantTrack: false)
        _ = try drawTwice(viewer)

        XCTAssertEqual(viewer.readTrackY, viewer.variantTrackY, "with no variant track nothing is stacked above the read tier")
    }

    // MARK: - Fixture

    /// The coverage strip's label: the legend key from x 4 and the words after it, from 3 points below the strip's top
    /// (`ReadTrackRenderer.drawCoverage`, the legend key at `minX + 4, minY + 4` and the text at `minY + 3`).
    private func depthLabelFrame(of viewer: SequenceViewerView) -> CGRect {
        CGRect(x: 4, y: viewer.readTrackY + 3, width: 150, height: 11)
    }

    /// Draws twice, since the annotation track's bottom is measured during a draw and the second draw reads it.
    private func drawTwice(_ viewer: SequenceViewerView) throws -> [CGRect] {
        let rep = try XCTUnwrap(viewer.bitmapImageRepForCachingDisplay(in: viewer.bounds))
        viewer.cacheDisplay(in: viewer.bounds, to: rep)
        viewer.cacheDisplay(in: viewer.bounds, to: rep)
        return viewer.lastDrawnLoadingBadgeRects
    }

    private func makeViewer(variantCount: Int, filterAllOut: Bool, withVariantTrack: Bool = true) throws -> SequenceViewerView {
        let bundle = try makeBundle(withVariantTrack: withVariantTrack)
        let controller = ViewerViewController()
        controller.loadView()
        retained = controller
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        viewer.viewController = controller
        viewer.setReferenceBundle(bundle)
        controller.referenceFrame = ReferenceFrame(
            chromosome: chromosome, start: 0, end: Double(length), pixelWidth: 900, sequenceLength: length
        )
        let whole = GenomicRegion(chromosome: chromosome, start: 0, end: length)
        viewer.cachedAnnotationRegion = whole
        viewer.cachedBundleAnnotations = []
        viewer.cachedVariantRegion = whole
        if filterAllOut { viewer.variantFilterText = "no variant has this name" }
        viewer.cachedVariantAnnotations = (0..<variantCount).map {
            SequenceAnnotation(type: .snp, name: "variant\($0)", chromosome: chromosome, start: 100 + $0, end: 101 + $0, strand: .unknown)
        }
        viewer.layoutSubtreeIfNeeded()
        return viewer
    }

    private func makeBundle(withVariantTrack: Bool) throws -> ReferenceBundle {
        let bundleURL = root.appendingPathComponent("capsule.lungfishref", isDirectory: true)
        let genomeDir = bundleURL.appendingPathComponent("genome", isDirectory: true)
        try FileManager.default.createDirectory(at: genomeDir, withIntermediateDirectories: true)
        let bases = String(repeating: "ACGT", count: length / 4)
        let header = ">\(chromosome)\n"
        try "\(header)\(bases)\n".write(
            to: genomeDir.appendingPathComponent("sequence.fa"), atomically: true, encoding: .utf8
        )
        let offset = header.utf8.count
        try "\(chromosome)\t\(length)\t\(offset)\t\(length)\t\(length + 1)\n"
            .write(to: genomeDir.appendingPathComponent("sequence.fa.fai"), atomically: true, encoding: .utf8)
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Capsule Reference",
            identifier: "org.lungfish.tests.variant-status-capsule",
            source: SourceInfo(organism: "Test organism", assembly: "capsule"),
            genome: GenomeInfo(
                path: "genome/sequence.fa",
                indexPath: "genome/sequence.fa.fai",
                totalLength: Int64(length),
                chromosomes: [
                    ChromosomeInfo(name: chromosome, length: Int64(length), offset: Int64(offset), lineBases: length, lineWidth: length + 1)
                ]
            ),
            variants: withVariantTrack
                ? [VariantTrackInfo(id: "v", name: "V", path: "v.bcf", indexPath: "v.csi", databasePath: "variants.db")]
                : []
        )
        return ReferenceBundle(url: bundleURL, manifest: manifest)
    }
}
