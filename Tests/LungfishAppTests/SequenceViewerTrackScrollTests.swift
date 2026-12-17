// SPDX-License-Identifier: MIT
import AppKit
import LungfishCore
import LungfishWorkflow
import XCTest
@testable import LungfishApp

@MainActor
final class SequenceViewerTrackScrollTests: XCTestCase {
    // One sample lane above a much taller read stack, at the window size reported in #43.
    private func fixture(samples: Int = 1) -> ViewerViewController {
        _ = NSApplication.shared
        let controller = ViewerViewController()
        _ = controller.view
        let view = controller.viewerView!
        view.setFrameSize(NSSize(width: 812.5, height: 430))
        let frame = ReferenceFrame(chromosome: "example", start: 1000, end: 1375, pixelWidth: 812, sequenceLength: 4000)
        frame.leadingInset = 121
        frame.trailingInset = 12
        controller.referenceFrame = frame
        controller.enhancedRulerView.referenceFrame = frame
        view.showVariants = true
        view.sampleDisplayState.showGenotypeRows = true
        view.cachedSampleCount = samples
        view.cachedGenotypeData = GenotypeDisplayData(
            sampleNames: (0..<samples).map { "Sample \($0)" },
            sites: [VariantSite(position: 1100, ref: "A", alt: "G", variantType: "SNP", genotypes: ["Sample 0": .het])],
            region: GenomicRegion(chromosome: "example", start: 1000, end: 1375)
        )
        let sampleY = view.variantTrackY + view.effectiveSummaryBarHeight + view.effectiveSummaryToRowGap
        view.lastVariantBottomY = sampleY + CGFloat(samples) * view.sampleDisplayState.rowHeight
        view.showReads = true
        view.lastRenderedReadY = max(290, view.lastVariantBottomY + 100)
        view.verticallyCompressContigSetting = false
        view.lastRenderedReadTier = .base
        view.cachedPackedReads = (0..<75).map { row in
            (row, AlignedRead(name: "row-\(row)", flag: 0, chromosome: "example", position: 1000,
                              mapq: 60, cigar: [.init(op: .match, length: 300)],
                              sequence: String(repeating: "A", count: 300), qualities: Array(repeating: 30, count: 300)))
        }
        view.readContentHeight = ReadTrackRenderer.totalHeight(rowCount: 75, tier: .base)
        return controller
    }

    // Send a local wheel event. No mouse movement or event posting to the desktop.
    private func wheel(_ view: SequenceViewerView, at point: NSPoint, x: Int32 = 0, down: Int32 = 0,
                       units: CGScrollEventUnit = .pixel) throws {
        // Express down in view coordinates regardless of the user's per-axis override.
        let sign = SequenceViewerView.scrollDirectionSign(
            for: AppSettings.shared.verticalScrollDirection, isDirectionInvertedFromDevice: false
        )
        let raw = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2,
                                        wheel1: Int32(sign) * down, wheel2: x, wheel3: 0))
        raw.flags = []
        let target = view.convert(point, to: nil)
        let initial = try XCTUnwrap(NSEvent(cgEvent: raw)).locationInWindow
        raw.location = CGPoint(x: raw.location.x + target.x - initial.x, y: raw.location.y - target.y + initial.y)
        let event = try XCTUnwrap(NSEvent(cgEvent: raw))
        XCTAssertEqual(view.convert(event.locationInWindow, from: nil).y, point.y, accuracy: 1)
        view.scrollWheel(with: event)
    }

    func testPageOverReadsMovesTheHitRowBelowASingleGenotypeLane() throws {
        let controller = fixture()
        let view = try XCTUnwrap(controller.viewerView)
        let point = NSPoint(x: 500, y: view.lastRenderedReadY + 45)
        let before = try XCTUnwrap(view.readAtPoint(point))
        let beforeDraws = view.testDisplayInvalidationCount
        try wheel(view, at: point, down: 120)
        XCTAssertGreaterThan(view.testDisplayInvalidationCount, beforeDraws)
        XCTAssertGreaterThan(view.readScrollOffset, 0)
        XCTAssertNotEqual(try XCTUnwrap(view.readAtPoint(point)).id, before.id)
        XCTAssertEqual(view.genotypeScrollOffset, 0)
        XCTAssertEqual(controller.referenceFrame?.start, 1000)
        try wheel(view, at: point, down: -120)
        XCTAssertEqual(view.readScrollOffset, 0)
        XCTAssertEqual(view.readAtPoint(point)?.id, before.id)
    }

    func testPageOverTallGenotypeLaneMovesOnlyTheSamples() throws {
        let controller = fixture(samples: 100)
        let view = try XCTUnwrap(controller.viewerView)
        try wheel(view, at: NSPoint(x: 500, y: 340), down: 120)
        XCTAssertGreaterThan(view.genotypeScrollOffset, 0)
        XCTAssertEqual(view.readScrollOffset, 0)
        XCTAssertEqual(controller.referenceFrame?.start, 1000)
    }

    func testHorizontalWheelMovesRulerAndRowsTogether() throws {
        let controller = fixture()
        let view = try XCTUnwrap(controller.viewerView)
        let frame = try XCTUnwrap(controller.referenceFrame)
        let point = NSPoint(x: 500, y: view.lastRenderedReadY + 45)
        let before = frame.screenPosition(for: 1200)
        try wheel(view, at: point, x: -320)
        XCTAssertGreaterThan(abs(frame.screenPosition(for: 1200) - before), 200)
        XCTAssertEqual(controller.enhancedRulerView.referenceFrame?.start, frame.start)
        XCTAssertEqual(view.readScrollOffset, 0)
        try wheel(view, at: point, x: 320)
        XCTAssertEqual(frame.start, 1000, accuracy: 0.001)
        XCTAssertEqual(frame.end, 1375, accuracy: 0.001)
        view.scrollRedrawTimer?.invalidate()
    }

    func testLineWheelPansWithoutMovingTheReadStack() throws {
        let controller = fixture()
        let view = try XCTUnwrap(controller.viewerView)
        let frame = try XCTUnwrap(controller.referenceFrame)
        let point = NSPoint(x: 500, y: view.lastRenderedReadY + 45)
        try wheel(view, at: point, x: -3, units: .line)
        XCTAssertNotEqual(Int(frame.start), 1000)
        XCTAssertEqual(controller.enhancedRulerView.referenceFrame?.start, frame.start)
        XCTAssertEqual(view.readScrollOffset, 0)
        view.scrollRedrawTimer?.invalidate()
    }
}
