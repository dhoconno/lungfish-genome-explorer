// AnnotationTableDrawerSampleEditBundleProbeTests.swift - Lane SV1 probe VARIANT-INLINE-EDIT-UNRESOLVED-BUNDLE-NOT-SAVED
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The drawer's inline sample metadata edit only logs when `variantDatabaseBundleURL(from:)` finds no enclosing bundle
// (`AnnotationTableDrawerView+SampleMetadata.swift`, "could not resolve enclosing bundle"). The resolver walks up from
// each variant database's path, as written, to the first folder whose extension starts with `lungfish`. The app opens
// a variant database only as a member of a `.lungfishref` bundle (`AnnotationSearchIndex.openVariantDatabases` takes
// `bundle.memberURL`, a path under the bundle's own URL), and the samples tab lists only the samples of those
// databases. This probe pins that the resolver finds the bundle in each place a person can open one: outside any
// project and inside a project, where it must name the bundle, not the project.

import AppKit
import XCTest
import LungfishTestSupport
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishApp
@testable import LungfishOperations

@MainActor
final class AnnotationTableDrawerSampleEditBundleProbeTests: XCTestCase {

    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "drawer-sample-edit-bundle")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    private static let vcf = """
        ##fileformat=VCFv4.2
        ##contig=<ID=chr1,length=1000>
        ##INFO=<ID=DP,Number=1,Type=Integer,Description="Depth">
        ##FORMAT=<ID=GT,Number=1,Type=String,Description="Genotype">
        #CHROM\tPOS\tID\tREF\tALT\tQUAL\tFILTER\tINFO\tFORMAT\tS1
        chr1\t100\trs100\tA\tG\t40\tPASS\tDP=20\tGT\t0/1

        """

    /// A bundle opened from a folder outside any project, as File > Open opens one.
    func testTheInlineEditFindsABundleOpenedOutsideAProject() throws {
        let bundleURL = scratch.appendingPathComponent("Loose.lungfishref", isDirectory: true)
        let drawer = try openDrawer(onBundleAt: bundleURL)
        XCTAssertEqual(
            drawer.resolvedBundle?.standardizedFileURL.path, bundleURL.standardizedFileURL.path,
            "the inline edit resolves the bundle it edits")
    }

    /// A bundle inside a project resolves to the bundle, not to the project folder around it.
    func testTheInlineEditFindsABundleInsideAProject() throws {
        let bundleURL = scratch
            .appendingPathComponent("Study.lungfish", isDirectory: true)
            .appendingPathComponent("Reference.lungfishref", isDirectory: true)
        let drawer = try openDrawer(onBundleAt: bundleURL)
        XCTAssertEqual(
            drawer.resolvedBundle?.standardizedFileURL.path, bundleURL.standardizedFileURL.path,
            "the inline edit resolves the bundle, not the project")
    }

    // MARK: - Helpers

    private struct OpenedDrawer {
        let drawer: AnnotationTableDrawerView
        let index: AnnotationSearchIndex
        @MainActor var resolvedBundle: URL? { drawer.variantDatabaseBundleURL(from: index) }
    }

    /// Imports the fixture into `variants/track.db` of the bundle at `bundleURL` and opens it as the viewer does.
    private func openDrawer(onBundleAt bundleURL: URL) throws -> OpenedDrawer {
        let variants = bundleURL.appendingPathComponent("variants", isDirectory: true)
        try FileManager.default.createDirectory(at: variants, withIntermediateDirectories: true)
        let vcfURL = scratch.appendingPathComponent("\(UUID().uuidString).vcf")
        try Self.vcf.write(to: vcfURL, atomically: true, encoding: .utf8)
        _ = try VariantDatabase.createFromVCF(vcfURL: vcfURL, outputURL: variants.appendingPathComponent("track.db"))
        let track = VariantTrackInfo(
            id: "track", name: "track", path: "variants/track.bcf", indexPath: "variants/track.bcf.csi",
            databasePath: "variants/track.db"
        )
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Probe",
            identifier: "test.sv1.inline-edit-bundle",
            source: SourceInfo(organism: "Test", assembly: "test"),
            genome: GenomeInfo(path: "seq.fa.gz", indexPath: "seq.fa.gz.fai", totalLength: 1_000, chromosomes: []),
            variants: [track]
        )
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: ReferenceBundle(url: bundleURL, manifest: manifest), chromosomes: [])
        XCTAssertEqual(index.variantDatabaseHandles.count, 1, "Precondition: the viewer opened the bundle's database")
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 800, height: 200))
        drawer.setSearchIndex(index)
        return OpenedDrawer(drawer: drawer, index: index)
    }
}
