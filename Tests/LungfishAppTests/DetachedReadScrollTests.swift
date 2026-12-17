// SPDX-License-Identifier: MIT
import AppKit
import LungfishCore
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishApp

@MainActor
final class DetachedReadScrollTests: XCTestCase {
    func testBaseRowsMoveWithTheirHitTargets() async throws {
        try await checkReadScroll(span: 400)
    }

    func testPackedRowsMoveWithTheirHitTargets() async throws {
        try await checkReadScroll(span: 800)
    }

    private func checkReadScroll(span: Int) async throws {
        _ = NSApplication.shared
        let controller = ViewerViewController()
        _ = controller.view
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = SequenceViewerView.DetachedAlignmentSource(
            identityURL: path, contig: .init(name: "example", length: span),
            provider: AlignmentDataProvider(alignmentPath: path.path, indexPath: path.path + ".bai"),
            referenceSequence: String(repeating: "A", count: span)
        )
        XCTAssertTrue(controller.displayDetachedAlignment(source))
        let frame = try XCTUnwrap(controller.referenceFrame)
        let view = try XCTUnwrap(controller.viewerView)
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 340)
        frame.pixelWidth = 800
        view.verticallyCompressContigSetting = false
        let region = GenomicRegion(chromosome: "example", start: 0, end: span)
        view.cachedDepthRegion = region
        view.cachedReadRegion = region
        // The first row alone reaches x = 500. The others all overlap its left end.
        view.cachedAlignedReads = (0..<75).map { row in
            let length = row == 0 ? span * 4 / 5 : span / 4
            return AlignedRead(name: "row-\(row)", flag: 0, chromosome: "example", position: row == 0 ? 0 : 10,
                               mapq: 60, cigar: [.init(op: .match, length: length)],
                               sequence: String(repeating: "A", count: length), qualities: Array(repeating: 30, count: length))
        }
        _ = view.prepareDetachedReadLayout(region: region, frame: frame)
        let ready = await waitUntil(budget: .lookup) { view.cachedPackedReads.count == 75 && view.inFlightPackKey == nil }
        XCTAssertTrue(ready)
        let before = try render(view)
        let point = NSPoint(x: 500, y: view.lastRenderedReadY + 3)
        XCTAssertEqual(view.readAtPoint(point)?.name, "row-0")
        XCTAssertTrue(try hasReadPixel(before, at: point))
        view.readScrollOffset = 105
        let after = try render(view)
        XCTAssertEqual(view.readScrollOffset, 105)
        XCTAssertNil(view.readAtPoint(point))
        XCTAssertFalse(try hasReadPixel(after, at: point), "The first row must leave the screen with its click target")
        let left = NSPoint(x: 125, y: point.y)
        XCTAssertNotNil(view.readAtPoint(left))
        XCTAssertTrue(try hasReadPixel(after, at: left))

        // Selecting the hidden first row must not paint its highlight over coverage.
        view.readScrollOffset = 35
        let unselected = try render(view)
        let above = NSPoint(x: point.x, y: point.y - 35)
        view.testSetSelectedReadIDs([try XCTUnwrap(view.cachedAlignedReads.first).id])
        let selected = try render(view)
        XCTAssertEqual(try pixel(unselected, at: above), try pixel(selected, at: above))

        view.readScrollOffset = 10_000
        _ = try render(view)
        XCTAssertEqual(view.readScrollOffset, view.readContentHeight - (view.bounds.height - view.lastRenderedReadY))
    }

    private func render(_ view: SequenceViewerView) throws -> CGContext {
        let bitmap = try XCTUnwrap(CGContext(
            data: nil, width: 800, height: 340, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        bitmap.translateBy(x: 0, y: 340)
        bitmap.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        view.draw(view.bounds)
        return bitmap
    }

    // Compare with an unoccupied column on the same scan line, independent of the color theme.
    private func hasReadPixel(_ bitmap: CGContext, at point: NSPoint) throws -> Bool {
        try pixel(bitmap, at: point) != pixel(bitmap, at: NSPoint(x: 740, y: point.y))
    }

    private func pixel(_ bitmap: CGContext, at point: NSPoint) throws -> UInt32 {
        let x = try XCTUnwrap((0..<bitmap.width).contains(Int(point.x)) ? Int(point.x) : nil)
        let y = try XCTUnwrap((0..<bitmap.height).contains(Int(point.y)) ? Int(point.y) : nil)
        return try XCTUnwrap(bitmap.data).load(fromByteOffset: bitmap.bytesPerRow * y + x * 4, as: UInt32.self)
    }
}
