// SPDX-License-Identifier: MIT

import LungfishIO
@testable import LungfishPangenomeUI
import Testing

struct GBZScaleTests {
    @Test func zoomHoldsThePointerAcrossChromosomeAndSmallScales() {
        let track = 12_669...248_387_323
        let scale = GBZScale(track, width: track.count, anchor: track.lowerBound)
        #expect(scale.range == track)
        for x in [0, 0.01, 0.21, 0.499, 0.5, 0.84, 1.0] {
            var zoom = scale
            let pivot = scale.base(at: x)
            for _ in 0..<14 {
                zoom = zoom.zoom(by: 5, at: x)
                #expect(abs(zoom.base(at: x) - pivot) <= 1)
                #expect(track.contains(zoom.range.lowerBound))
                #expect(track.contains(zoom.range.upperBound))
            }
            #expect(zoom.range.count == 1)
            #expect(zoom.zoom(by: 1e-10, at: x).range == track)
        }
    }

    @Test func arbitraryPansClampAndAllowMoreThanOneWindow() {
        let scale = GBZScale(11...50_010, width: 1000, anchor: 25_011)
        #expect(scale.shifted(3.125).range.lowerBound == scale.range.lowerBound + 3125)
        #expect(scale.shifted(-0.125).range.lowerBound == scale.range.lowerBound - 125)
        #expect(scale.shifted(1e250).range == 49_011...50_010)
        #expect(scale.shifted(-1e250).range == 11...1010)
        #expect(scale.shifted(.nan) == scale)
        #expect(scale.zoom(by: 0, at: 0.5) == scale)
        let short = GBZScale(300...306, width: 100, anchor: 300)
        #expect(short.zoom(by: 100, at: 0.5).range == 303...303)
        #expect(short.shifted(1).range == short.range)
    }

    @Test func overviewRangesAreExplicitAndDoNotExtendGraphBudgets() throws {
        let query = try GBZRegion.parse("chr1:1-248,956,422", allowOverview: true)
        #expect(query.position == 124_478_211)
        #expect(query.interval?.count == 248_956_422)
        #expect(throws: PanError.self) { try GBZRegion.parse("chr1:1-248,956,422") }
        #expect(throws: PanError.self) {
            try GBZRegion(first: 1, last: 248_956_422, position: query.position, span: 248_956_422, custom: true)
        }
    }

    @Test func emptyProfileDoesNotPresentAnyData() {
        let bins = GBZProfile(spans: []).bins(1...100, count: 200)
        #expect(bins.count == 100)
        #expect(bins.allSatisfy { $0.covered == 0 && $0.density == nil })
    }

    @Test func fixedWindowsAreAnchoredToTheReference() {
        let bounds = 12_669...248_387_323
        #expect(GBZScan.covering(24_999...50_001, in: bounds, bin: 25_000) == 12_669...75_000)
        #expect(GBZScan.covering(100_001...200_000, in: bounds, bin: 100_000) == 100_001...200_000)
        #expect(GBZScan.covering(248_300_000...248_380_000, in: bounds, bin: 100_000) == 248_200_001...248_387_323)
        let profile = GBZProfile(spans: [])
        #expect(profile.fixed(24_999...50_001, width: 25_000).count == 3)
        #expect(profile.fixed(1...248_956_422, width: 25_000).count == 9959)
        #expect(profile.fixed(1...248_956_422, width: 100_000).count == 2490)
        #expect(profile.fixed(1...200, width: 0).isEmpty)
    }

    @Test func zoomCanRetainAnOffCenterReferenceBase() throws {
        let source = GBZScale(1...248_956_422, width: 100_000, anchor: 1_000_017, fraction: 0.2)
        let zoomed = source.zoom(by: 100, at: 0.2)
        let range = zoomed.range
        let window = try GBZRegion(first: 1, last: 248_956_422, position: range.lowerBound + 499, span: 1000)
        let anchored = window.focused(at: 1_000_017)
        #expect(anchored.range == range)
        #expect(anchored.position == 1_000_017)
        #expect(anchored.focused(at: 1) == anchored)
        #expect(zoomed.zoom(by: 1000, at: 0.2).range == 1_000_017...1_000_017)
    }

    @Test func letterCentersRoundTripAndZoomKeepsTheChosenCell() {
        for size in [1, 2, 5, 10, 80, 81, 100_000] {
            let scale = GBZScale(1...248_956_422, width: size, anchor: 1_000_017)
            for i in 0...200 {
                let x = Double(i) / 200
                let base = scale.base(at: x)
                #expect(scale.base(at: scale.center(of: base)) == base)
                #expect(scale.zoom(by: 2, at: x).base(at: x) == base)
            }
        }
        let ten = GBZScale(1...100, width: 10, anchor: 1)
        #expect(ten.base(at: 0.09) == 1)
        #expect(ten.base(at: 0.10) == 2)
    }
}
