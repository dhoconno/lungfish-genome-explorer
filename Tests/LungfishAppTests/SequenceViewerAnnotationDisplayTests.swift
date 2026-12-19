// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishApp

@MainActor
final class SequenceViewerAnnotationDisplayTests: XCTestCase {
    private let length = 2_000_000

    private func bundle(withDatabase: Bool) throws -> ReferenceBundle {
        let temp = try TestTempDirectory.make(prefix: "viewer-annotation-display")
        addTeardownBlock { TestTempDirectory.cleanup(temp) }
        let root = temp.appendingPathComponent("Practice.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if withDatabase {
            let bed = temp.appendingPathComponent("input.bed")
            // The last feature is outside the first 50,000 rows and far from the dense cluster.
            let early = "chr1\t1000\t1200\tearly\t0\t+\t1000\t1200\t0\t1\t200\t0\tgene\tID=a\n"
            let late = "chr1\t1999900\t2000000\tlate\t0\t+\t1999900\t2000000\t0\t1\t100\t0\tgene\tID=b\n"
            try (String(repeating: early, count: 50_000) + late).write(to: bed, atomically: true, encoding: .utf8)
            let rows = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: root.appendingPathComponent("features.db"))
            XCTAssertEqual(rows, 50_001)
        }
        let manifest = BundleManifest(
            formatVersion: "1.0", name: "Annotation display", identifier: "org.lungfish.annotation-display",
            source: SourceInfo(organism: "Test", assembly: "Example"),
            genome: GenomeInfo(path: "seq.fa", indexPath: "seq.fa.fai", totalLength: Int64(length), chromosomes: [
                ChromosomeInfo(name: "chr1", length: Int64(length), offset: 0, lineBases: 80, lineWidth: 81)
            ]),
            annotations: [AnnotationTrackInfo(id: "genes", name: "Genes", path: "features.db", databasePath: "features.db",
                                              annotationType: .custom, featureCount: 50_001, source: "Test")]
        )
        try manifest.save(to: root)
        return ReferenceBundle(url: root, manifest: manifest)
    }

    private func whole() -> ReferenceFrame {
        ReferenceFrame(chromosome: "chr1", start: 0, end: Double(length), pixelWidth: 400, sequenceLength: length)
    }

    private func viewport(_ viewer: SequenceViewerView, _ frame: ReferenceFrame) -> SequenceViewerView.AnnotationViewport {
        viewer.annotationViewport(frame: frame, region: SequenceViewerView.visibleRegion(of: frame))
    }

    private func settle(_ viewer: SequenceViewerView) async {
        await waitUntil(budget: .lookup) { !viewer.isFetchingAnnotations }
        XCTAssertFalse(viewer.isFetchingAnnotations)
    }

    func testWholeChromosomeSummaryIncludesLastBinAndZoomFetchesItsFeatures() async throws {
        let source = try bundle(withDatabase: true)
        let viewer = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        viewer.setReferenceBundle(source)
        let frame = whole()
        let wide = viewport(viewer, frame)
        viewer.ensureAnnotations(bundle: source, viewport: wide)
        await settle(viewer)
        let track = try XCTUnwrap(viewer.annotationLoad.density(for: wide)?.first)
        XCTAssertEqual(track.count, 50_001)
        XCTAssertEqual(track.bins.first, 50_000)
        XCTAssertEqual(track.bins.last, 1)
        XCTAssertNil(viewer.cachedAnnotationRegion)
        XCTAssertTrue(viewer.cachedBundleAnnotations.isEmpty)
        let generation = viewer.annotationFetchGeneration
        viewer.ensureAnnotations(bundle: source, viewport: wide)
        XCTAssertEqual(viewer.annotationFetchGeneration, generation)

        viewer.annotationFilterText = "LATE"
        let filtered = viewport(viewer, frame)
        XCTAssertNil(viewer.annotationLoad.density(for: filtered))
        viewer.ensureAnnotations(bundle: source, viewport: filtered)
        await settle(viewer)
        let result = try XCTUnwrap(viewer.annotationLoad.density(for: filtered)?.first)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.bins.first, 0)
        XCTAssertEqual(result.bins.last, 1)

        frame.start = 1_999_000
        let zoom = viewport(viewer, frame)
        XCTAssertNil(viewer.annotationLoad.density(for: zoom))
        viewer.ensureAnnotations(bundle: source, viewport: zoom)
        await settle(viewer)
        XCTAssertTrue(viewer.cachedAnnotationRegion?.contains(zoom.region) == true)
        XCTAssertFalse(viewer.cachedAnnotationRegion?.contains(wide.region) == true)
        XCTAssertEqual(viewer.cachedBundleAnnotations.map(\.name), ["late"])
        XCTAssertEqual(viewer.cachedBundleAnnotations.first?.qualifier("annotation_db_track_id"), "genes")
        let detailGeneration = viewer.annotationFetchGeneration
        frame.start -= 300
        viewer.annotationFilterText = ""
        viewer.ensureAnnotations(bundle: source, viewport: viewport(viewer, frame))
        XCTAssertEqual(viewer.annotationFetchGeneration, detailGeneration, "Complete detail rows support local panning and filtering.")
    }

    func testDenseViewportIdentityIncludesPanWidthAndEveryFilter() {
        let viewer = SequenceViewerView(frame: .zero)
        let frame = whole()
        frame.end -= 10_000
        let original = viewport(viewer, frame)
        viewer.annotationLoad = .density(original, [])
        XCTAssertNotNil(viewer.annotationLoad.density(for: original))
        frame.pan(by: 1)
        XCTAssertFalse(viewer.annotationLoad.matches(viewport(viewer, frame)))
        frame.pan(by: -1)
        frame.leadingInset = 12
        XCTAssertFalse(viewer.annotationLoad.matches(viewport(viewer, frame)))
        frame.leadingInset = 0
        viewer.visibleAnnotationTypes = [.gene]
        XCTAssertFalse(viewer.annotationLoad.matches(viewport(viewer, frame)))
        viewer.visibleAnnotationTypes = nil
        viewer.setLocalAnnotationRenderFilterKeys(["genes:12"])
        XCTAssertFalse(viewer.annotationLoad.matches(viewport(viewer, frame)))
        viewer.setLocalAnnotationRenderFilterKeys(nil)
        viewer.setAnnotationTrackDisplayState(.init(order: [], hiddenTrackIDs: ["genes"]))
        XCTAssertFalse(viewer.annotationLoad.matches(viewport(viewer, frame)))
        viewer.setAnnotationTrackDisplayState(.init(order: ["genes"], displayNames: ["genes": "New name"]))
        XCTAssertTrue(viewer.annotationLoad.matches(viewport(viewer, frame)))
    }

    func testLoadFailureIsDistinctFromEmptyAndDoesNotRetryOnEveryRedraw() async throws {
        let source = try bundle(withDatabase: false)
        let viewer = SequenceViewerView(frame: .zero)
        viewer.setReferenceBundle(source)
        let frame = whole()
        let wide = viewport(viewer, frame)
        viewer.ensureAnnotations(bundle: source, viewport: wide)
        await settle(viewer)
        guard case .failed(let key, let message) = viewer.annotationLoad else {
            return XCTFail("A missing annotation database must surface a failure.")
        }
        XCTAssertEqual(key, wide)
        XCTAssertFalse(message.isEmpty)
        XCTAssertNil(viewer.cachedAnnotationRegion)
        let generation = viewer.annotationFetchGeneration
        viewer.ensureAnnotations(bundle: source, viewport: wide)
        XCTAssertEqual(viewer.annotationFetchGeneration, generation)
        frame.start += 100
        viewer.ensureAnnotations(bundle: source, viewport: viewport(viewer, frame))
        XCTAssertEqual(viewer.annotationFetchGeneration, generation + 1)
        viewer.setReferenceBundle(source)
        XCTAssertFalse(viewer.isFetchingAnnotations)
        XCTAssertFalse(viewer.annotationLoad.matches(viewport(viewer, frame)))
    }
}
