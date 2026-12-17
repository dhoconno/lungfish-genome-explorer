// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class GBZCohortIndexTests: XCTestCase {
    private func fixture() throws -> GBZGraph {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LungfishIOTests/Resources/Pangenome/vg-fragments.gbz")
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try GBZGraph(file: file)
    }

    func testComparisonResourceLimitsStateTheReason() {
        XCTAssertNil(GBZCohortIndex.resourceLimit(paths: 256, visits: 40_000_000, nodeSpan: 2_000_000))
        XCTAssertEqual(GBZCohortIndex.resourceLimit(paths: 1, visits: 4, nodeSpan: 1), "Needs at least two paths")
        XCTAssertEqual(GBZCohortIndex.resourceLimit(paths: 257, visits: 400, nodeSpan: 8), "Over 256 paths")
        XCTAssertEqual(GBZCohortIndex.resourceLimit(paths: 32, visits: 40_000_001, nodeSpan: 8), "Over 40 million visits")
        XCTAssertEqual(GBZCohortIndex.resourceLimit(paths: 32, visits: 500, nodeSpan: 2_000_001), "Node ID span exceeds 2 million")
    }

    func testEntireIndexMatchesIndependentLFTraversalInOriginalPathOrder() async throws {
        let graph = try fixture()
        // Only "ref" is an RS reference. The mixed panel should not trigger
        // automatic expansion, but its walks exercise the same decoder.
        XCTAssertFalse(GBZCohortIndex.eligible(graph))
        XCTAssertEqual(GBZCohortIndex.restriction(graph), "Every sample must be a reference")
        let index = try await GBZCohortIndex.load(graph)
        XCTAssertEqual(index.walks.count, graph.paths.count)
        var expected = [Int: [[Int]]]()
        for (p, path) in graph.paths.enumerated() {
            let walk = index.walks[p]
            XCTAssertEqual(walk.path.sample, path.sample)
            XCTAssertEqual(walk.path.phase, path.phase)
            XCTAssertEqual(walk.path.contig, path.contig)
            XCTAssertEqual(walk.first, path.start + 1)
            var position = try graph.start(of: p)
            var base = path.start + 1
            for i in 0..<walk.count {
                let current = try XCTUnwrap(position)
                let value = try graph.advance(current)
                XCTAssertEqual(walk.position(i), current)
                XCTAssertEqual(walk.handle(i), current.handle)
                XCTAssertEqual(walk.length(i), value.length)
                XCTAssertEqual(walk.start(i), base)
                XCTAssertEqual(walk.step(at: base), i)
                XCTAssertEqual(walk.step(at: base + value.length - 1), i)
                expected[current.handle >> 1, default: []].append([p, i])
                base += value.length
                position = value.next
            }
            XCTAssertNil(position)
            XCTAssertEqual(walk.last, base - 1)
            XCTAssertNil(walk.step(at: base))
            XCTAssertNil(walk.step(at: path.start))
        }
        for id in graph.minNodeID...graph.maxNodeID {
            let hits = index.occurrences(of: id).map { [$0.pathIndex, $0.stepIndex] }
            XCTAssertEqual(hits, expected[id] ?? [])
        }
        XCTAssertTrue(index.occurrences(of: Int.min).isEmpty)
        XCTAssertTrue(index.occurrences(of: Int.max).isEmpty)
    }

    func testRepeatsReverseStrandsAndDisjointFragmentsRemainDistinct() throws {
        let index = try GBZCohortIndex(fixture())
        XCTAssertEqual(MemoryLayout<GBZCohortIndex.Hit>.stride, 4)
        let repeats = index.occurrences(of: 9)
        XCTAssertEqual(repeats.map(\.stepIndex), Array(stride(from: 0, to: 520, by: 2)))
        let positions = repeats.map { index.walks[$0.pathIndex].position($0.stepIndex) }
        XCTAssertEqual(Set(positions).count, 260)
        let hits = index.occurrences(of: 2)
        XCTAssertEqual(hits.count, 4)
        XCTAssertEqual(hits.map { index.walks[$0.pathIndex].handle($0.stepIndex) }.sorted(), [4, 4, 4, 5])
        let fragments = index.walks.filter { $0.path.sample == "ref" && $0.path.contig == "toy" }
        XCTAssertEqual(fragments.map { $0.first...$0.last }.sorted { $0.lowerBound < $1.lowerBound }, [11...20, 41...44])
        XCTAssertTrue(fragments.allSatisfy { $0.step(at: 21) == nil })
    }

    func testCancelledRequestDoesNotReturnPartialIndex() async throws {
        let graph = try fixture()
        let result = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await GBZCohortIndex.load(graph)
        }
        do {
            _ = try await result.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}
