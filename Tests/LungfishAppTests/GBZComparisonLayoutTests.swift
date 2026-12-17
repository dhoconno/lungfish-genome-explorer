// SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
@testable import LungfishPangenomeUI
import XCTest

extension PangenomeRouteTests {
    /// An invented example for native design review without sharing project data.
    func testComparisonLayout() async throws {
        guard let directory = ProcessInfo.processInfo.environment["LUNGFISH_COMPARE_LAYOUT"] else {
            throw XCTSkip("Supply an output directory to capture comparison layouts.")
        }
        _ = NSApplication.shared
        let session = GBZCohortSession()
        let names = (0..<26).map { $0 == 0 ? "Reference" : "Sample \($0)" }
        let members = names.enumerated().map { i, name in
            GBZCohortMap.Member(id: name, fragments: [i], isReference: i == 0, trace: nil, crossings: [], copies: [])
        }
        let span = 1...48_000
        let map = GBZCohortMap(range: span, feature: 21400...26300, limited: false, members: members,
                               names: names, contigs: names)
        var blocks = [GBZComparison.Block]()
        for column in 0..<48 {
            var cells = [GBZComparison.Cell]()
            for i in 0..<26 {
                let n = (i / 3 + column / 4) % 6
                let cell: GBZComparison.Cell
                if i == 0 || n == 0 || column.isMultiple(of: 9) { cell = .same }
                else if n == 5 && column > 21 { cell = .unresolved }
                else if n == 4 && column < 20 { cell = .multiple }
                else { cell = .alternative(max(1, n - 2)) }
                cells.append(cell)
            }
            var evidence = Array(repeating: GBZComparison.Evidence(), count: cells.count)
            for (start, member, symbol) in [(8, 6, "↷"), (24, 22, "≠")] where (start..<start+4).contains(column) {
                cells[member] = .unresolved
                evidence[member] = .init(symbol: symbol, bridge: (start*1000+1)...((start+4)*1000),
                                         columns: start..<start+4)
            }
            if column == 16 { evidence[6].symbol = "↶" }
            if column == 35 { evidence[22].symbol = "↗" }
            blocks.append(.init(range: (column*1000+1)...(column*1000+1000), cells: cells, evidence: evidence))
        }
        let comparison = GBZComparison(blocks: blocks, limited: false)
        session.pinned = ["Sample 6", "Sample 22"]
        session.selectedID = "Sample 6"
        session.selectedBlock = 19
        let window = NSWindow(contentRect: NSRect(x: 25, y: 75, width: 1020, height: 585),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.title = "Comparison · synthetic design fixture"
        window.contentView = NSHostingView(rootView: VStack {
            HStack { GBZComparisonTools(map: map, session: session); Spacer() }
            GBZComparisonView(map: map, comparison: comparison, session: session,
                scale: GBZScale(span, width: span.count, anchor: 1, fraction: 0), interact: { _ in })
        }.frame(width: 980, height: 540).padding().font(.caption).background(Color(nsColor: .windowBackgroundColor)))
        window.setContentSize(NSSize(width: 1020, height: 585))
        window.center()
        window.makeKeyAndOrderFront(nil)
        let content = try XCTUnwrap(window.contentView)
        for (mode, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            window.appearance = NSAppearance(named: mode)
            content.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            await Task.yield()
            let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(bitmap.pixelsWide, 800)
            try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"), options: .atomic)
        }
    }
}
