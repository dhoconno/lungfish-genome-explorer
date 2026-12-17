// SPDX-License-Identifier: MIT
import AppKit
import LungfishIO
@testable import LungfishPangenomeUI
import LungfishTestSupport
import XCTest

extension PangenomeRouteTests {
    /// Reference and example lengths independently replayed from HPRC signed GBWT ranks.
    func exerciseTransit(_ state: GBZState, window: NSWindow, shots: URL?) async throws {
        let original = (track: state.track, base: state.position, span: state.span,
                        range: state.overviewRange, gene: state.genes.selected)
        let focus = 29_944_201

        func navigate(_ reference: String, _ contig: String, _ base: Int, span: Int = 1000) async {
            let start = ContinuousClock.now
            state.navigate(reference: reference, contig: contig, position: base, span: span)
            let ready = await LungfishTestSupport.waitUntil(timeout: .seconds(45)) {
                state.loaded && state.position == base && state.track.reference == reference
                    && state.track.contig == contig && state.selection != nil && state.snapshot?.key == state.selection
            }
            print("GBZ transit navigation", reference, contig, base, start.duration(to: ContinuousClock.now))
            XCTAssertTrue(ready, state.loadError ?? state.inputError ?? "Awaiting selected graph position")
            XCTAssertNil(state.loadError)
        }

        func frame(_ width: Int?, label: String, splits: Int? = nil) async throws -> GBZTransitResult {
            let base = state.position
            let start = ContinuousClock.now
            let expected: ClosedRange<Int>
            if let width {
                let lower = base - (width - 1) / 2
                expected = lower...(lower + width - 1)
                state.preset(width)
            } else {
                expected = state.trackBounds
                state.fit()
            }
            let key = GBZScan(track: state.track, range: expected)
            let ready = await LungfishTestSupport.waitUntil(timeout: .seconds(45)) {
                state.transitResult?.key == key && (splits == nil || state.referenceRead?.key == key)
            }
            print("GBZ transit display", label, expected, start.duration(to: ContinuousClock.now))
            XCTAssertTrue(ready, "Waiting for \(label) \(expected)")
            let result = try XCTUnwrap(state.transitResult)
            XCTAssertEqual(result.key, key)
            XCTAssertEqual(state.transitRange, expected)
            XCTAssertEqual(state.position, base)
            if let splits {
                let strip = try XCTUnwrap(state.referenceRead?.data)
                XCTAssertEqual(strip.range, expected)
                XCTAssertEqual(strip.splits.count, splits)
            }
            if let shots {
                try await capture(window, at: shots.appendingPathComponent("zoom-\(label).png"))
            }
            return result
        }

        await navigate("GRCh38", "chr6", focus)
        XCTAssertEqual(state.selection?.segmentID, "163152692")
        let generation = state.generation
        let single = try await frame(1, label: "1", splits: 0)
        let context = try XCTUnwrap(single.plan?.walk, single.message ?? "Missing context for one base")
        XCTAssertEqual(context.range.count, 1000)
        XCTAssertTrue(context.range.contains(focus))
        XCTAssertEqual(context.lines.first?.baseCount, 1000)
        XCTAssertEqual(state.referenceRead?.data.recorded, 1)

        for (width, splits, left, right, counts, steps) in [
            (1000, 74, 464, 464, [1000, 1019, 1019, 1000, 1000, 1000], [144, 145, 145, 144, 144, 144]),
            (25_000, 1714, 402, 462, [25_000, 23_126, 23_210, 25_024, 24_904, 24_556],
             [3273, 3161, 3186, 3274, 3264, 3252]),
            (100_000, 4322, 402, 464, [100_000, 162_756, 98_092, 100_033, 100_019, 97_996],
             [8350, 8351, 8226, 8354, 8349, 8233])
        ] {
            let result = try await frame(width, label: String(width), splits: splits)
            let plan = try XCTUnwrap(result.plan, result.message ?? "Missing walk at \(width) bp")
            let walk = plan.walk
            let reference = try XCTUnwrap(walk.lines.first)
            XCTAssertEqual(walk.range, result.key.range)
            XCTAssertEqual(walk.leftVisits, left)
            XCTAssertEqual(walk.rightVisits, right)
            XCTAssertEqual(walk.attempted, 24)
            XCTAssertEqual(walk.lines.map(\.baseCount), counts)
            XCTAssertEqual(walk.lines.map { $0.steps.count }, steps)
            XCTAssertEqual(Set(walk.lines.map(\.pathIndex)).count, 6)
            XCTAssertEqual(reference.sample, "GRCh38")
            XCTAssertEqual(reference.pathIndex, 39_316)
            XCTAssertEqual(state.referenceRead?.data.recorded, width)
            XCTAssertEqual(plan.detours.count, walk.lines.count)
            XCTAssertTrue(plan.detours.first?.isEmpty == true)
            XCTAssertTrue(plan.detours.dropFirst().contains { !$0.isEmpty })
            XCTAssertEqual(plan.lengths.count, walk.lines.count)
            for (line, (ranges, lengths)) in zip(walk.lines, zip(plan.detours, plan.lengths)) {
                XCTAssertEqual(ranges.count, lengths.count)
                XCTAssertTrue(ranges.allSatisfy { $0.lowerBound >= 0 && $0.upperBound <= width })
                let skipped = ranges.reduce(0) { $0 + $1.count }
                XCTAssertEqual(width - skipped + lengths.reduce(0, +), line.baseCount)
                XCTAssertEqual(line.steps.first, reference.steps.first)
                XCTAssertEqual(line.steps.last, reference.steps.last)
                XCTAssertEqual(line.steps.count, line.lengths.count)
                XCTAssertEqual(line.lengths.reduce(0, +) - line.firstTrim - line.lastTrim, line.baseCount)
            }
        }
        let fit = try await frame(nil, label: "fit")
        XCTAssertEqual(fit.key.range, 1...170_805_979)
        XCTAssertNil(fit.plan)
        let profile = try XCTUnwrap(state.transitProfile)
        XCTAssertEqual(profile.track, state.track)
        let bins = profile.value.bins(fit.key.range, count: 1024)
        XCTAssertEqual(bins.reduce(0) { $0 + $1.covered }, 170_805_979)
        XCTAssertEqual(bins.reduce(0) { $0 + $1.measured }, 170_756_897)
        XCTAssertEqual(state.generation, generation)

        await navigate("CHM13", "chr2", 90_038_523, span: 100)
        let dense = try await frame(25_000, label: "dense-25000", splits: 8784)
        let denseWalk = try XCTUnwrap(dense.plan?.walk, dense.message ?? "Missing dense walk")
        XCTAssertEqual(denseWalk.leftVisits, 1295)
        XCTAssertEqual(denseWalk.rightVisits, 2145)
        XCTAssertEqual(denseWalk.lines.map(\.baseCount), [25_000, 25_050, 25_048, 25_049, 25_056, 25_049])
        let gap = try await frame(100_000, label: "gap-100000", splits: 14_243)
        XCTAssertEqual(state.referenceRead?.data.recorded, 61_115)
        XCTAssertNil(gap.plan, "A gap cannot be crossed by connecting independent fragments.")

        await navigate(original.track.reference, original.track.contig, original.base, span: original.span)
        state.overviewRange = original.range
        if let gene = original.gene {
            let restored = await LungfishTestSupport.waitUntil(timeout: .seconds(15)) {
                state.genes.reference == original.track.reference && state.genes.source != nil
            }
            XCTAssertTrue(restored)
            if restored { state.genes.select(gene, in: state) }
        }
        XCTAssertEqual(state.position, original.base)
        XCTAssertEqual(state.track, original.track)
        XCTAssertEqual(state.genes.selected, original.gene)
    }
}
