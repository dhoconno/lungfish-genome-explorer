import AppKit
import XCTest
@testable import LungfishApp
import LungfishCore
@testable import LungfishIO
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class SequenceViewerAlignmentAvailabilityTests: XCTestCase {
    private let region = GenomicRegion(chromosome: "chr1", start: 100, end: 200)

    private func makeBundle() throws -> ReferenceBundle {
        let url = try TestTempDirectory.make(prefix: "synthetic-track-availability")
        addTeardownBlock { TestTempDirectory.cleanup(url) }
        for name in ["present.bam", "present.bam.bai", "unindexed.bam"] {
            try Data().write(to: url.appendingPathComponent(name))
        }
        let tracks = ["absent", "unindexed", "present"].map { id in
            AlignmentTrackInfo(id: id, name: id, sourcePath: "\(id).bam", indexPath: "\(id).bam.bai")
        }
        return ReferenceBundle(url: url, manifest: BundleManifest(
            name: "Availability", identifier: "test.synthetic",
            source: SourceInfo(organism: "Synthetic", assembly: "test"), alignments: tracks
        ))
    }

    private func provider(_ body: String, in bundle: ReferenceBundle) throws -> AlignmentDataProvider {
        let script = bundle.url.appendingPathComponent(UUID().uuidString)
        try ("#!/bin/sh\n" + body + "\n").write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return AlignmentDataProvider(
            alignmentPath: bundle.url.appendingPathComponent("present.bam").path,
            indexPath: bundle.url.appendingPathComponent("present.bam.bai").path,
            samtoolsPath: script.path
        )
    }

    func testUnresolvedTrackNeverShowsAnotherTrackAndAggregateIsPartial() throws {
        let view = SequenceViewerView(frame: .zero)
        let bundle = try makeBundle()
        view.setReferenceBundle(bundle)
        XCTAssertEqual(view.activeAlignmentProviders().map(\.trackId), ["present"])
        let token = view.beginDepthFetch(bundleURL: bundle.url, trackID: nil, region: region)
        XCTAssertTrue(view.commitDepthFetch(token, points: [.init(position: 120, depth: 6)], region: region))
        XCTAssertEqual(view.depthStripState(for: region), .incomplete)
        XCTAssertNil(view.cachedCoverageStats)
        for id in ["absent", "unindexed"] {
            view.visibleAlignmentTrackIDSetting = id
            XCTAssertTrue(view.activeAlignmentProviders().isEmpty)
            XCTAssertEqual(view.depthStripState(for: region), .failed(.unavailable))
            XCTAssertFalse(view.needsDepthFetch(for: region))
            XCTAssertFalse(view.needsReadFetch(for: region))
            XCTAssertNotNil(view.readStatus(for: region))
            XCTAssertNil(view.measuredDepth(chromosome: "chr1", position: 120))
            XCTAssertNil(view.cachedDepthRegion)
            XCTAssertNil(view.cachedReadRegion)
            XCTAssertFalse(view.commitDepthFetch(token, points: [], region: region))
        }
        view.visibleAlignmentTrackIDSetting = "present"
        XCTAssertTrue(view.needsDepthFetch(for: region))
        XCTAssertTrue(view.needsReadFetch(for: region))
        XCTAssertNil(view.readStatus(for: region))
    }

    func testEmptyAliasSurvivesRejectedFallbackAndNextWindowHasDepth() async throws {
        let bundle = try makeBundle()
        let view = SequenceViewerView(frame: .zero)
        let fake = try provider("""
        case "$*" in
            *"chr1:"*) exit 1 ;;
            *"1:1-"*) exit 0 ;;
            *) printf '1\\t50101\\t7\\n' ;;
        esac
        """, in: bundle)
        view.alignmentDataProviders = [("present", fake)]
        view.alignmentChromosomeAliasMap = ["chr1": "1"]
        view.fetchDepthAsync(bundle: bundle, region: region)
        await waitUntil(timeout: .seconds(30)) { !view.isFetchingDepth }
        XCTAssertEqual(view.depthStripState(for: region), .empty)
        let next = GenomicRegion(chromosome: "chr1", start: 50_100, end: 50_200)
        view.fetchDepthAsync(bundle: bundle, region: next)
        await waitUntil(timeout: .seconds(30)) { !view.isFetchingDepth }
        XCTAssertEqual(view.measuredDepth(chromosome: "chr1", position: 50_100), 7)
    }

    func testAliasFailureCanRecoverButTwoErrorsPreserveOriginal() async throws {
        let recovered = try await SequenceViewerView.fetchWithAlignmentAlias(primary: "1", fallback: "chr1") { name in
            if name == "1" { throw AlignmentFetchError.invalidRegion(name) }
            return [8]
        }
        XCTAssertEqual(recovered, [8])
        for emptyFallback in [false, true] {
            do {
                let _: [Int] = try await SequenceViewerView.fetchWithAlignmentAlias(primary: "1", fallback: "chr1") { name in
                    if name == "1" { throw AlignmentFetchError.samtoolsFailed("incomplete output") }
                    if emptyFallback { return [] }
                    throw AlignmentFetchError.invalidRegion(name)
                }
                XCTFail("The failed query was treated as measured depth")
            } catch AlignmentFetchError.samtoolsFailed(let reason) {
                XCTAssertEqual(reason, "incomplete output")
            }
        }
    }

    func testZoomGetsNewRetryBudgetEvenWhenFetchPaddingCoversWholeContig() {
        let view = SequenceViewerView(frame: .zero)
        let expanded = GenomicRegion(chromosome: "chr1", start: 0, end: 300)
        for _ in 0..<view.maxDepthFetchRetries {
            let token = view.beginDepthFetch(bundleURL: nil, trackID: nil, region: expanded)
            XCTAssertTrue(view.abandonDepthFetch(token, failure: .timeout, viewport: region))
        }
        XCTAssertFalse(view.needsDepthFetch(for: region))
        let zoom = GenomicRegion(chromosome: "chr1", start: 125, end: 175)
        XCTAssertTrue(view.needsDepthFetch(for: zoom))
        XCTAssertEqual(view.depthStripState(for: zoom), .loading)
        let token = view.beginDepthFetch(bundleURL: nil, trackID: nil, region: expanded)
        XCTAssertTrue(view.abandonDepthFetch(token, failure: .timeout, viewport: zoom))
        XCTAssertEqual(view.depthFetchConsecutiveFailures, 1)
    }

    func testReadFailureRemainsUncachedAndPartialReadSuccessIsLabeled() async throws {
        let bundle = try makeBundle()
        let view = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        let failure = try provider("exit 1", in: bundle)
        view.alignmentDataProviders = [("bad", failure)]
        view.fetchReadsAsync(bundle: bundle, region: region)
        await waitUntil(timeout: .seconds(30)) { !view.isFetchingReads }
        XCTAssertNil(view.cachedReadRegion)
        XCTAssertNotNil(view.readStatus(for: region))
        XCTAssertFalse(view.needsReadFetch(for: region))
        XCTAssertTrue(view.needsReadFetch(for: .init(chromosome: "chr1", start: 200, end: 300)))
        view.alignmentDataProviders.append(("good", try provider("exit 0", in: bundle)))
        view.fetchReadsAsync(bundle: bundle, region: region)
        await waitUntil(timeout: .seconds(30)) { !view.isFetchingReads }
        XCTAssertTrue(view.cachedReadRegion?.contains(region) == true)
        XCTAssertTrue(view.readStatus(for: region)?.contains("Some tracks") == true)
        view.invalidateAlignmentFetchState()
        XCTAssertNil(view.readStatus(for: region))
    }

    func testUnavailableStripDrawsStatusButNoNumericLegend() throws {
        let view = SequenceViewerView(frame: NSRect(x: 0, y: 0, width: 800, height: 60))
        let token = view.beginDepthFetch(bundleURL: nil, trackID: nil, region: region)
        XCTAssertTrue(view.abandonDepthFetch(token, failure: .missingTool))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 800, height: 60, bitsPerComponent: 8, bytesPerRow: 3200,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.clear(view.bounds)
        context.translateBy(x: 0, y: 60)
        context.scaleBy(x: 1, y: -1)
        let frame = ReferenceFrame(chromosome: "chr1", start: 100, end: 200, pixelWidth: 800)
        view.drawDepthStrip(region: region, frame: frame, context: context, rect: view.bounds)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt32.self)
        let ink = (0..<800).filter { x in (0..<60).contains { pixels[$0 * 800 + x] != 0 } }
        XCTAssertFalse(ink.isEmpty)
        XCTAssertTrue(ink.allSatisfy { $0 < 500 }, "Unexpected right-hand max and mean depth labels")
    }
}
