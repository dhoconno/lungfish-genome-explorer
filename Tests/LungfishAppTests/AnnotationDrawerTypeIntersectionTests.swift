// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
import LungfishOperations
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class AnnotationDrawerTypeIntersectionTests: XCTestCase {
    // Use the drawer's real SQLite query and click-time export capture, without an export panel.
    private final class Sources: AnnotationTableDrawerDelegate {
        let bundle: URL
        init(_ bundle: URL) { self.bundle = bundle }
        func annotationDrawerAdditionalExportSources(_ drawer: AnnotationTableDrawerView) throws -> [URL] {
            [bundle.appendingPathComponent(BundleManifest.filename)]
        }
        func annotationDrawer(_ drawer: AnnotationTableDrawerView, didSelectAnnotation result: AnnotationSearchIndex.SearchResult) {}
        func annotationDrawer(_ drawer: AnnotationTableDrawerView, didDeleteVariants count: Int) {}
        func annotationDrawer(_ drawer: AnnotationTableDrawerView, didResolveGeneRegions regions: [GeneRegion]) {}
        func annotationDrawer(_ drawer: AnnotationTableDrawerView, didUpdateVisibleVariantRenderKeys keys: Set<String>?) {}
        func annotationDrawerDidDragDivider(_ drawer: AnnotationTableDrawerView, deltaY: CGFloat) {}
        func annotationDrawerDidFinishDraggingDivider(_ drawer: AnnotationTableDrawerView) {}
    }

    private func fixture(in root: URL) throws -> (AnnotationTableDrawerView, Sources) {
        let bundle = try AnnotationDrawerBundleFixture.makeBundle(
            in: root, named: "Synthetic", trackNames: ["Features"], openedCount: 0)
        let bed = root.appendingPathComponent("features.bed")
        let rows = """
        chr1\t10\t90\tTurn\t0\t+\t10\t90\t0\t1\t80\t0\tgene\tID=g
        chr1\t20\t60\tTurn.1\t0\t+\t20\t60\t0\t1\t40\t0\texon\tID=e
        chr1\t25\t50\tTurn.c\t0\t+\t25\t50\t0\t1\t25\t0\tCDS\tID=c
        chr2\t20\t60\tTurn.other\t0\t+\t20\t60\t0\t1\t40\t0\texon\tID=other
        """
        try (rows + "\n").write(to: bed, atomically: true, encoding: .utf8)
        let url = bundle.appendingPathComponent("annotations/track-0.db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: url)
        let database = try AnnotationDatabase(url: url)
        let index = AnnotationSearchIndex(referenceTracks: [("track-0", "Features", database)])
        _ = NSApplication.shared
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.setAllowedChromosomes(["chr1"])
        drawer.setSearchIndex(index)
        let sources = Sources(bundle)
        drawer.delegate = sources
        XCTAssertEqual(Set(drawer.availableAnnotationTypes), ["gene", "exon", "CDS"])
        XCTAssertEqual(drawer.totalAnnotationCount, 3)
        return (drawer, sources)
    }

    func testDisjointTypesClearTheDisplayedRowsRegionAndRenderKeys() async throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let (drawer, sources) = try fixture(in: root)
        defer { withExtendedLifetime(sources) {} }
        drawer.setAnnotationViewportFilterEnabled(true)
        drawer.selectNoTypes(drawer)
        let gene = drawer.makeTypeChipButton(type: "gene")
        gene.state = .on
        drawer.typeChipToggled(gene)
        let loaded = await waitUntil(budget: .lookup) { drawer.activeAnnotationQueryCancelToken == nil }
        XCTAssertTrue(loaded)
        XCTAssertEqual(drawer.displayedAnnotations.map(\.name), ["Turn"])
        XCTAssertEqual(drawer.annotationSearchRegion?.chromosome, "chr1")
        XCTAssertEqual(drawer.lastEmittedVisibleAnnotationRenderKeys?.count, 1)

        drawer.annotationFilterText = "Turn type=exon"
        drawer.updateDisplayedAnnotations()
        let settled = await waitUntil(budget: .lookup) { drawer.activeAnnotationQueryCancelToken == nil }
        XCTAssertTrue(settled)
        XCTAssertTrue(drawer.displayedAnnotations.isEmpty)
        XCTAssertTrue(drawer.baseDisplayedAnnotationRows.isEmpty)
        XCTAssertNil(drawer.annotationSearchRegion)
        XCTAssertEqual(drawer.lastEmittedVisibleAnnotationRenderKeys, Set<String>())
        XCTAssertTrue(drawer.tooManyLabel.isHidden)

        drawer.selectAllTypes(drawer)
        let restored = await waitUntil(budget: .lookup) { drawer.activeAnnotationQueryCancelToken == nil }
        XCTAssertTrue(restored)
        XCTAssertEqual(drawer.displayedAnnotations.map(\.name), ["Turn.1"])
    }

    func testAllMatchingCapturesTheIntersectionAndChromosomeScopeAtClick() throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        let (drawer, sources) = try fixture(in: root)
        defer { withExtendedLifetime(sources) {} }
        let exon = try XCTUnwrap(drawer.displayedAnnotations.first { $0.name == "Turn.1" }?.annotationRowId)
        let gene = try XCTUnwrap(drawer.displayedAnnotations.first { $0.name == "Turn" }?.annotationRowId)
        drawer.visibleAnnotationTypes = ["gene"]
        drawer.annotationFilterText = "Turn type=exon"
        let pending = try drawer.captureAnnotationTableExport(scope: .allMatching)
        XCTAssertNotNil(pending.bundleURL)
        drawer.visibleAnnotationTypes = Set(drawer.availableAnnotationTypes)
        let snapshot = try pending.collect { false }
        XCTAssertEqual(snapshot.queryDescription["types"], "gene")
        XCTAssertEqual(snapshot.queryDescription["text"], "Turn type=exon")
        XCTAssertEqual(snapshot.queryDescription["allowedChromosomes"], "chr1")
        XCTAssertEqual(snapshot.rowIdentities, [])
        XCTAssertTrue(snapshot.table.rows.isEmpty)
        XCTAssertEqual(snapshot.sourceURLs.map(\.lastPathComponent), [BundleManifest.filename])
        XCTAssertThrowsError(try pending.collect { true }) { error in
            XCTAssertEqual(error.localizedDescription, "The table export query was cancelled.")
        }

        func ids(_ buttons: Set<String>, _ text: String) throws -> [String] {
            drawer.visibleAnnotationTypes = buttons
            drawer.annotationFilterText = text
            return try drawer.captureAnnotationTableExport(scope: .allMatching).collect { false }.rowIdentities
        }
        let all = Set(drawer.availableAnnotationTypes)
        XCTAssertEqual(try ids(all, "Turn type=exon"), ["track-0:\(exon)"])
        XCTAssertEqual(try ids([], "type:exon"), ["track-0:\(exon)"])
        XCTAssertEqual(try ids(["exon"], ""), ["track-0:\(exon)"])
        XCTAssertEqual(try ids(["gene"], "Turn"), ["track-0:\(gene)"])
        XCTAssertEqual(try ids(["gene", "exon"], "Turn; type=CDS,exon"), ["track-0:\(exon)"])
        XCTAssertEqual(try ids(["gene"], "type = exon"), [])
        XCTAssertEqual(try ids([], "").count, 3)
    }
}
