// SPDX-License-Identifier: MIT

import AppKit
@testable import LungfishPangenomeUI
import Testing

struct PanGraphRibbonTests {
    @MainActor
    @Test func fitsOrientedHumanIDsInNarrowAndWidePanes() {
        let label = "203904462+" as NSString
        let needed = label.size(withAttributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        ]).width
        for width: CGFloat in [350, 400, 450, 520, 540, 680, 770, 940, 1040, 1450, 2200] {
            let layout = PanGraphRibbon(width: width, longIDs: true, preceding: 1599, following: 1500)
            let occupied = layout.labelWidth + 32 + 24 + 16
                + CGFloat(layout.columns) * layout.cellWidth + CGFloat(layout.columns - 1) * layout.gap
            #expect(layout.cellWidth >= needed)
            #expect(occupied <= width)
            #expect(layout.columns >= (width < 450 ? 2 : 3))
            #expect(layout.columns <= 15)
        }
    }

    @Test func sameColumnForDifferentVisitOrdinalsAndPathBoundaries() {
        let layout = PanGraphRibbon(width: 450, longIDs: true, preceding: 1599, following: 1500)
        #expect(layout.ordinals(count: 3100, center: 1599, reverse: false) == [1598, 1599, 1600])
        #expect(layout.ordinals(count: 3100, center: 1599, reverse: true) == [1600, 1599, 1598])
        #expect(layout.ordinals(count: 3, center: 0, reverse: false) == [nil, 0, 1])
        #expect(layout.ordinals(count: 3, center: 0, reverse: true) == [1, 0, nil])
        #expect(layout.ordinals(count: 1, center: 0, reverse: true) == [nil, 0, nil])
        #expect(layout.ordinals(count: 0, center: 0, reverse: false) == [nil, nil, nil])
    }

    @Test func showsMoreNeighborsAtTheFirstAndLastAnchorSteps() {
        let first = PanGraphRibbon(width: 450, longIDs: true, preceding: 0, following: 9)
        #expect(first.ordinals(count: 10, center: 0, reverse: false) == [0, 1, 2])
        #expect(first.ordinals(count: 10, center: 9, reverse: true) == [9, 8, 7])
        let last = PanGraphRibbon(width: 450, longIDs: true, preceding: 9, following: 0)
        #expect(last.ordinals(count: 10, center: 9, reverse: false) == [7, 8, 9])
        let short = PanGraphRibbon(width: 450, longIDs: false, preceding: 4, following: 5)
        #expect(short.columns > last.columns)
    }
}
