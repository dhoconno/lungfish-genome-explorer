// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishTestSupport
import XCTest

final class GFAIntervalTests: XCTestCase {
    private func read(_ lines: String) throws -> GFAGraph {
        let folder = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(folder) }
        let file = folder.appendingPathComponent("coordinates.gfa")
        try Data(lines.utf8).write(to: file)
        return try GFAGraph.read(file)
    }

    func testIntervalLookupMatchesVisitScanForOverlapsAndRepeats() throws {
        let graph = try read("""
            S\ta\tGACT
            S\tb\tAG
            S\tc\tCTAA
            L\ta\t+\tb\t-\t2M
            L\tb\t-\tb\t-\t2M
            L\tb\t-\tc\t+\t2M
            P\tmixed\ta+,b-,b-,c+\t*
            """)
        XCTAssertEqual(try graph.sequence(for: graph.paths[0]), "GACTAA")
        let expected: [Range<Int64>] = [0..<4, 2..<4, 2..<4, 2..<6]
        for lower in Int64(0)...7 {
            for upper in lower...8 {
                let range = lower..<upper
                let matches = graph.occurrences(pathIndex: 0, in: range)
                let indices = expected.indices.filter { !range.isEmpty && expected[$0].overlaps(range) }
                XCTAssertEqual(matches.map(\.stepIndex), indices)
                XCTAssertEqual(matches.map(\.offset), indices.map { expected[$0].lowerBound })
            }
        }
        XCTAssertEqual(graph.occurrences(pathIndex: 0, in: 2..<3, limit: 2).map(\.stepIndex), [0, 1])
        XCTAssertTrue(graph.occurrences(pathIndex: 0, in: 2..<3, limit: 0).isEmpty)
        XCTAssertTrue(graph.occurrences(pathIndex: -1, in: 2..<3).isEmpty)
        XCTAssertTrue(graph.occurrences(pathIndex: 0, in: -1..<3).isEmpty)
    }

    func testWalkQueriesUseLocalCoordinatesAndAllowKnownLengthsWithoutBases() throws {
        let graph = try read("""
            S\ta\t*\tLN:i:3000000000
            S\tb\tCT
            L\ta\t+\tb\t+\t0M
            W\tseed\t0\tctg\t8\t3000000010\t>a>b
            """)
        let path = graph.paths[0]
        XCTAssertEqual(path.start, 8)
        XCTAssertEqual(path.length, 3_000_000_002)
        XCTAssertThrowsError(try graph.sequence(for: path))
        let hits = graph.occurrences(pathIndex: 0, in: 2_999_999_999..<Int64.max)
        XCTAssertEqual(hits.map(\.stepIndex), [0, 1])
        XCTAssertEqual(hits.map(\.offset), [0, 3_000_000_000])
    }

    func testJumpHasNoContinuousAxis() throws {
        let graph = try read("""
            S\ta\tAC
            S\tb\tAA
            J\ta\t+\tb\t+\t10
            P\tgap\ta+;b+\t10J
            """)
        XCTAssertNil(graph.paths[0].length)
        XCTAssertTrue(graph.occurrences(pathIndex: 0, in: 0..<20).isEmpty)
        XCTAssertEqual(graph.occurrences(of: "b").map(\.stepIndex), [1])
    }

    func testStableIntervalsRequireCompleteNonnegativeNonoverflowingTags() throws {
        let graph = try read("""
            S\ta\tAC\tSN:Z:chrToy\tSO:i:0\tSR:i:0
            S\tb\tTT\tSR:i:2\tSN:Z:ctg\tSO:i:2000
            S\tc\tGG\tSN:Z:ctg\tSO:i:0
            S\td\tGG\tSN:Z:ctg\tSO:i:-1\tSR:i:0
            S\te\tGG\tSN:Z:ctg\tSO:i:9223372036854775807\tSR:i:0
            S\tf\t*\tSN:Z:ctg\tSO:i:5\tSR:i:0
            """)
        XCTAssertEqual(graph.segment("a")?.stableInterval?.range, 0..<2)
        let alt = try XCTUnwrap(graph.segment("b")?.stableInterval)
        XCTAssertEqual(alt.name, "ctg")
        XCTAssertEqual(alt.rank, 2)
        XCTAssertEqual(alt.range, 2000..<2002)
        XCTAssertEqual(graph.segments.compactMap(\.stableInterval).count, 2)
        XCTAssertTrue(graph.paths.isEmpty)
    }
}
