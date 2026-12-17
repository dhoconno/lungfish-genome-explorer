// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import Testing

struct GraphLocusTests {
    private func read(_ source: String) throws -> GFAGraph {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gfa")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try GFAGraph.read(url, panSNDelimiter: "#")
    }

    @Test func walkCoordinatesAreAbsoluteAndKeepMultipleHits() async throws {
        let data = try read("""
        H\tVN:Z:1.1
        S\ta\tAC
        S\tb\tGT
        L\ta\t+\tb\t-\t0M
        W\tp\t1\tchr6\t5000000\t5000004\t>a<b
        W\tq\t1\tchr6\t5000000\t5000004\t>a<b

        """)
        let first = data.initialSelection
        let hits = try await GraphLocus.find("chr6:5,000,001", graph: data, current: first)
        #expect(hits.map(\.target.pathIndex) == [0, 1])
        #expect(hits.map(\.target.segmentID) == ["a", "a"])
        let named = try await GraphLocus.find("q#1#chr6:5000004", graph: data, current: first)
        #expect(named.map(\.target.pathIndex) == [1])
        let end = try await GraphLocus.find("5000004", graph: data, current: first)
        #expect(end.map(\.target.segmentID) == ["b"])
        #expect(end.first?.target.stepIndex == 1)
        for query in ["chr6:5000000", "5000005", "1", "6:5000001"] {
            let missing = try await GraphLocus.find(query, graph: data, current: first)
            #expect(missing.isEmpty)
        }
    }

    @Test func exactIdentifierPrecedesSubstring() async throws {
        let graph = try read("S\t100\tAA\nS\t10\tTT\nS\t1\tC\n")
        let matches = try await PangenomeGraphSearch(paths: false, text: "1").results(graph)
        #expect(matches == [2, 0, 1])
    }

    @Test func stableIntervalsAndInvalidNumbers() async throws {
        let graph = try read("S\tx\tAG\tSN:Z:chr7\tSO:i:49\tSR:i:0\n")
        let hits = try await GraphLocus.find("chr7:51", graph: graph, current: graph.initialSelection)
        #expect(hits.map(\.target.segmentID) == ["x"])
        for field in ["1,23", "-2", "", "0", "1.5", "9223372036854775808"] {
            #expect(GraphLocus.number(field) == nil)
        }
    }

    @MainActor @Test func partialAlternateIsDistinctFromMissingAndComplete() throws {
        let site = try PanCohort.Site(line: "1\t8\t.\tT\tC,A\t60\tPASS\t.\tGT\t.|.\t./2\t1|0\t0/0",
                                      ordinal: 0, sampleCount: 4)
        let kinds = site.calls.map { PanCohortState.CallFilter.classify($0) }
        #expect(kinds == [.missing, .partial, .alternate, .reference])
        #expect(site.calls[1].hasAlternate)
        #expect(site.calls.filter { PanCohortState.CallFilter.anyAlternate.includes($0) }.map(\.gt) == ["./2", "1|0"])
        #expect(site.calls.filter { PanCohortState.CallFilter.partialAlternate.includes($0) }.map(\.gt) == ["./2"])
    }
}
