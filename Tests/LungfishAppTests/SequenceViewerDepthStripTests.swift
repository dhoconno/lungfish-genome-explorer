import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
import LungfishWorkflow

@MainActor
final class SequenceViewerDepthStripTests: XCTestCase {
    private let region = GenomicRegion(chromosome: "test", start: 100, end: 200)

    func testMissingToolAndRetryAreDistinctFromMeasuredZero() {
        let view = SequenceViewerView(frame: .zero)
        let failure = SequenceViewerView.DepthFailure(AlignmentFetchError.samtoolsNotFound)
        XCTAssertEqual(failure, .missingTool)
        for _ in 0..<view.maxDepthFetchRetries {
            XCTAssertTrue(view.needsDepthFetch(for: region))
            let token = view.beginDepthFetch(bundleURL: nil, trackID: "A", region: region)
            XCTAssertEqual(view.depthStripState(for: region), .loading)
            XCTAssertTrue(view.abandonDepthFetch(token, failure: failure))
        }
        XCTAssertFalse(view.needsDepthFetch(for: region))
        XCTAssertEqual(view.depthStripState(for: region), .failed(.missingTool))
        XCTAssertNil(view.measuredDepth(chromosome: "test", position: 101))
        XCTAssertNil(view.cachedCoverageStats)

        let retry = view.beginDepthFetch(bundleURL: nil, trackID: "A", region: region)
        XCTAssertEqual(view.depthStripState(for: region), .loading)
        XCTAssertTrue(view.commitDepthFetch(retry, points: [], region: region))
        XCTAssertEqual(view.depthStripState(for: region), .empty)
        XCTAssertEqual(view.measuredDepth(chromosome: "test", position: 101), 0)
        XCTAssertNil(view.depthFetchFailure)
        XCTAssertFalse(view.needsDepthFetch(for: region))
    }

    func testPanPreservesIntersectionWithoutReportingUnmeasuredBases() {
        let view = SequenceViewerView(frame: .zero)
        let token = view.beginDepthFetch(bundleURL: nil, trackID: "A", region: region)
        XCTAssertTrue(view.commitDepthFetch(token, points: [.init(position: 160, depth: 7)], region: region))
        let adjacent = GenomicRegion(chromosome: "test", start: 150, end: 250)
        XCTAssertTrue(view.needsDepthFetch(for: adjacent))
        let pan = view.beginDepthFetch(bundleURL: nil, trackID: "A", region: adjacent)
        XCTAssertEqual(view.depthStripState(for: adjacent), .loading)
        XCTAssertEqual(view.depthStripState(for: region), .measured)
        XCTAssertEqual(view.depthStripState(for: .init(chromosome: "test", start: 100, end: 160)), .empty)
        XCTAssertEqual(view.measuredDepth(chromosome: "test", position: 160), 7)
        XCTAssertNil(view.measuredDepth(chromosome: "test", position: 200))
        XCTAssertNil(view.measuredDepth(chromosome: "other", position: 160))
        XCTAssertTrue(view.abandonDepthFetch(pan))
        XCTAssertEqual(view.depthStripState(for: adjacent), .failed(.unavailable))
        XCTAssertEqual(view.depthStripState(for: region), .measured)
    }

    func testPartialResultHasNoTotalsOrDepthTooltip() {
        let view = SequenceViewerView(frame: .zero)
        let token = view.beginDepthFetch(bundleURL: nil, trackID: nil, region: region)
        XCTAssertTrue(view.commitDepthFetch(token, points: [.init(position: 100, depth: 2)], region: region, partial: true))
        XCTAssertEqual(view.depthStripState(for: region), .incomplete)
        XCTAssertNil(view.cachedCoverageStats)
        XCTAssertNil(view.measuredDepth(chromosome: "test", position: 100))
    }

    func testAccessibleFailureClearsOnSwitchAndRejectsLateFailure() {
        let controller = ViewerViewController()
        _ = controller.view
        controller.referenceFrame = ReferenceFrame(chromosome: "test", start: 100, end: 200, pixelWidth: 800)
        let view = SequenceViewerView(frame: .zero)
        view.viewController = controller
        view.alignmentDataProviders = [("A", AlignmentDataProvider(alignmentPath: "/tmp/test.bam", indexPath: "/tmp/test.bai"))]
        let token = view.beginDepthFetch(bundleURL: nil, trackID: "A", region: region)
        XCTAssertTrue(view.abandonDepthFetch(token, failure: .missingTool))
        XCTAssertTrue(view.accessibilityHelp()?.contains("samtools") == true)
        view.invalidateAlignmentFetchState()
        XCTAssertFalse(view.abandonDepthFetch(token, failure: .missingTool))
        XCTAssertTrue(view.needsDepthFetch(for: region))
        XCTAssertEqual(view.depthStripState(for: region), .loading)
        XCTAssertFalse(view.accessibilityHelp()?.contains("samtools") == true)
        view.showReads = false
        XCTAssertNil(view.depthAccessibilityHelp)
    }
}
