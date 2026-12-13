import AppKit
import SwiftUI
import XCTest
import LungfishTestSupport
@testable import LungfishKit

@MainActor
final class ReportGridViewportTests: XCTestCase {
    // Three rows fit without vertical scrolling. Changing column widths must
    // never allow the header to drift into their space.
    func testHeaderStaysAboveAllThreeRowsWhenChangingLayouts() throws {
        _ = NSApplication.shared
        let rect = CGRect(x: 0, y: 0, width: 680, height: 420)
        let window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let state = Metrics()
        let host = NSHostingView(rootView: Probe(metrics: state))
        window.contentView = host
        host.frame = rect
        for width: CGFloat in [128, 85, 128] {
            state.width = width
            let ready = waitUntilOnRunLoop {
                host.layoutSubtreeIfNeeded()
                return state.header.width == width * 20 && state.rows.count == 3 &&
                    state.rows.values.allSatisfy { $0.width == width * 20 }
            }
            XCTAssertTrue(ready, "Missing geometry for column width \(width)")
            XCTAssertEqual(state.header.minY, 0, accuracy: 1, "Header must be at the top of the viewport")
            for i in 0..<3 {
                let frame = try XCTUnwrap(state.rows[i])
                XCTAssertLessThanOrEqual(state.header.maxY, frame.minY, "Header \(state.header) obscured row \(i): \(frame)")
                XCTAssertEqual(state.header.minX, frame.minX, accuracy: 1)
                XCTAssertLessThanOrEqual(frame.maxY, rect.height)
            }
        }
    }

    @MainActor @Observable
    final class Metrics {
        var width: CGFloat = 128
        @ObservationIgnored var header = CGRect.zero
        @ObservationIgnored var rows = [Int: CGRect]()
    }

    private struct Probe: View {
        let metrics: Metrics
        var body: some View {
            ReportGridViewport {
                Color.gray.frame(width: metrics.width * 20, height: 32)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("sheet")) } action: {
                        metrics.header = $0
                    }
            } rows: {
                ForEach(0..<3, id: \.self) { row in
                    Color.blue.frame(width: metrics.width * 20, height: 20)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("sheet")) } action: {
                            metrics.rows[row] = $0
                        }
                    Divider()
                }
            }
            .coordinateSpace(name: "sheet")
        }
    }
}
