// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import LungfishTestSupport
import Testing

struct GBZNavigationTests {
    private func read(_ rows: String) throws -> GFAGraph {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gfa")
        defer { try? FileManager.default.removeItem(at: url) }
        try rows.write(to: url, atomically: true, encoding: .utf8)
        return try GFAGraph.read(url)
    }

    @Test func positionsArePositiveAndRetainExactSequenceNames() throws {
        let locus = try GBZRegion.parse(" marker:1:29,943,003 ")
        #expect(locus.contig == "marker:1")
        #expect(locus.position == 29_943_003)
        let range = try GBZRegion.parse("chr6:29,943,000–29,944,000")
        #expect(range.interval == 29_943_000...29_944_000)
        #expect(range.position == 29_943_500)
        #expect(throws: PanError.self) { try GBZRegion.parse("1-5001") }
        #expect(throws: PanError.self) { try GBZRegion.parse("20-3") }
        let short = try GBZRegion.parse("1-100")
        #expect(short.interval == 1...100)
        #expect(short.position == 50)
        let plain = try GBZRegion.parse("1")
        #expect(plain.contig == nil)
        #expect(plain.position == 1)
        for field in ["", ":123", "x:", "0", "-1", "1,23", "1-", "9223372036854775808"] {
            #expect(throws: PanError.self) { try GBZRegion.parse(field) }
        }
        for position in [0, 100, 201] {
            #expect(throws: PanError.self) {
                try GBZRegion(first: 101, last: 200, position: position, span: 100)
            }
        }
        #expect(throws: PanError.self) { try GBZRegion(first: 1, last: 20, position: 1, span: 200) }
    }

    @Test func adjacentWindowsAtBothEndsDoNotSkipBasesOrOverflow() throws {
        let extent = GBZExtent(first: 1, last: Int.max)
        #expect(extent.base(at: 1) == .max)
        #expect(extent.base(at: 0) == 1)
        #expect(extent.base(at: .nan) == 1)
        #expect(abs(extent.base(at: 0.5) - Int.max / 2) <= 2)
        for width in [100, 1000, 5000] {
            let start = Int.max - width * 3 + 1
            let initial = try GBZRegion(first: start, last: .max, position: start, span: width)
            #expect(initial.range == start...(start + width - 1))
            let end = try GBZRegion(first: start, last: .max, position: .max, span: width)
            #expect(end.range == (Int.max - width + 1)...Int.max)
            let forward = initial.nextPosition(towardEnd: true, first: start, last: .max)
            let back = end.nextPosition(towardEnd: false, first: start, last: .max)
            #expect(forward == back)
            let middle = try GBZRegion(first: start, last: .max, position: forward, span: width)
            #expect(middle.range.lowerBound == initial.range.upperBound + 1)
            #expect(middle.range.upperBound == end.range.lowerBound - 1)
            let short = try GBZRegion(first: 100, last: 102, position: 102, span: width)
            #expect(short.range == 100...102)
        }
    }

    @Test func repeatedVisitsRemainSeparateWithSplitsAtTheLastBase() throws {
        let graph = try read("""
        H\tVN:Z:1.1
        S\ta\tAC
        S\tb\tT
        S\tc\tG
        L\ta\t+\tb\t+\t0M
        L\tc\t-\ta\t-\t0M
        L\tb\t+\ta\t+\t0M
        W\tref\t0\tscaffold\t100\t106\t>a>b>a>c

        """)
        let region = try GBZRegion(first: 101, last: 106, position: 104, span: 100)
        let ruler = try GBZRuler(graph: graph, pathIndex: 0, first: 101, region: region)
        #expect(ruler.splits == [102, 105])
        #expect(ruler.splitAfter(ruler.selection(at: 101, in: graph)) == 102)
        #expect(ruler.splitAfter(ruler.selection(at: 104, in: graph)) == 105)
        #expect(ruler.splitAfter(ruler.selection(at: 103, in: graph)) == nil)
        var reverse = try #require(ruler.selection(at: 101, in: graph))
        reverse.reverse = true
        #expect(ruler.splitAfter(reverse) == nil)
        #expect(ruler.splitAfter(PanSelection(segmentID: "a")) == nil)
        #expect(ruler.suggestedBase(near: 104) == 105)
        #expect(ruler.context(at: 104) == .init(preceding: "ACT", base: "A", following: "CG"))
        #expect(ruler.context(at: 107) == nil)
        #expect(ruler.selection(at: 101, in: graph)?.stepIndex == 0)
        #expect(ruler.selection(at: 104, in: graph)?.stepIndex == 2)
        #expect(ruler.selection(at: 104, in: graph)?.segmentID == "a")
        #expect(ruler.selection(at: 106, in: graph)?.stepIndex == 3)
        #expect(ruler.selection(at: 107, in: graph) == nil)
        #expect(ruler.base(at: .nan) == 101)
        #expect(ruler.base(at: 2) == 106)
        for base in ruler.range {
            #expect(ruler.base(at: ruler.fraction(at: base)) == base)
        }
        #expect(throws: PanError.self) { try GBZRuler(graph: graph, pathIndex: 1, first: 101, region: region) }
        #expect(throws: PanError.self) { try GBZRuler(graph: graph, pathIndex: 0, first: .max, region: region) }
        #expect(throws: PanError.self) { try GBZRuler(graph: graph, pathIndex: 0, first: 105, region: region) }
    }

    @Test func clippingDoesNotInventASplitAtTheWindowBoundary() throws {
        let graph = try read("""
        H\tVN:Z:1.1
        S\ta\tAACG
        S\tb\tG
        S\tc\tT
        L\ta\t-\tb\t+\t0M
        L\ta\t-\tc\t+\t0M
        W\tref\t0\tscaffold\t0\t5\t<a>b

        """)
        let region = try GBZRegion(first: 3, last: 3, position: 3, span: 100)
        let clipped = try GBZRuler(graph: graph, pathIndex: 0, first: 1, region: region)
        #expect(clipped.splits.isEmpty)
        #expect(clipped.context(at: 3) == .init(preceding: "", base: "T", following: ""))
        #expect(clipped.suggestedBase(near: 3) == 3)
        #expect(clipped.range == 3...3)
        #expect(clipped.fraction(at: 3) == 0.5)
        let anchor = try #require(clipped.selection(at: 3, in: graph))
        #expect(graph.focus(anchor).reverse)
        let full = try GBZRegion(first: 1, last: 5, position: 3, span: 100)
        let all = try GBZRuler(graph: graph, pathIndex: 0, first: 1, region: full)
        #expect(all.splits == [4])
        #expect(all.context(at: 1) == .init(preceding: "", base: "C", following: "GTTG"))
        let spanning = try GBZRegion(first: 1, last: 9, position: 2, span: 100)
        let cut = try GBZRuler(graph: graph, pathIndex: 0, first: 1, region: spanning)
        #expect(cut.clipped)
        #expect(cut.context(at: 6) == nil)
    }

    /// Use the external vg fixture shared with PanGBZTests. Only the two
    /// recorded intervals on toy are valid, although both fit in one window.
    @MainActor @Test func importedFragmentsDiscardStaleSelectionsAndNeverFillAGap() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let archive = try importedFixture(in: area)
        let state = GBZState(archive)
        let original = state.generation
        state.navigate(reference: "ref", contig: "toy", position: 16)
        let first = state.generation
        await state.load(original)
        #expect(!state.loaded)
        await state.load(first)
        #expect(state.loadError == nil)
        #expect(state.page?.ruler.range == 11...20)
        #expect(state.page?.ruler.clipped == true)
        #expect(state.position == 16)
        #expect(state.selection?.stepIndex == 3)
        #expect(state.page?.ruler.context(at: 16)?.base == "G")
        let repeated = try #require(state.selection)
        state.focus(13)
        #expect(state.selection?.stepIndex == 1)
        #expect(state.selection?.segmentID == repeated.segmentID)
        await state.inspect(repeated, generation: first)
        #expect(state.snapshot == nil)
        await state.inspect(state.selection, generation: first)
        #expect(state.snapshot?.key == state.selection)
        let matches = try #require(state.snapshot?.matches)
        let graph = try #require(state.graph)
        let visits = try await GBZVisitSearch(text: "ref").results(graph, matches: matches)
        #expect(visits.map(\.stepIndex) == [1, 3])
        let excluded = try await GBZVisitSearch(text: "opposite").results(graph, matches: matches)
        #expect(excluded.isEmpty)
        let reversed = try #require(state.snapshot?.reverseMatches)
        let both = try await GBZVisitSearch(text: "opposite").results(graph, matches: matches + reversed)
        #expect(both.count == 1)
        #expect(state.snapshot?.branchVisits[GFAStep(id: "4", reverse: false)] == 3)
        #expect(state.snapshot?.branchRecords[GFAStep(id: "4", reverse: false)] == 2)
        #expect(state.snapshot?.evidence.either.haplotypes == 3)
        #expect(state.snapshot?.evidence.referenceMatches == ["ref#0"])
        #expect(state.snapshot?.matches == matches)
        state.select(PanSelection(segmentID: "2"))
        #expect(!state.onReference)
        #expect(state.position == 13)

        state.text = "toy:30"
        state.submit()
        #expect(state.snapshot == nil)
        #expect(state.selection == nil)
        await state.load(state.generation)
        #expect(!state.loaded)
        #expect(state.loadError != nil)
        state.navigate(reference: "ref", contig: "toy", position: 41)
        let cancelled = state.generation
        state.cancel()
        await state.load(cancelled)
        #expect(state.loaded)
        #expect(state.page?.ruler.range == 11...20)
        #expect(state.position == 13)
        #expect(state.text == "13")
        #expect(state.selection == PanSelection(segmentID: "2"))
        #expect(state.loadError == nil)
        state.navigate(reference: "ref", contig: "toy", position: 41)
        await state.load(state.generation)
        #expect(state.page?.ruler.range == 41...44)
        #expect(state.onReference)
        #expect(state.position == 41)
        #expect(state.recent.first?.base == 13)
        #expect(state.page?.ruler.context(at: 41)?.following == "GCC")
    }

    private func importedFixture(in area: URL) throws -> PanGBZ {
        let input = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LungfishIOTests/Resources/Pangenome/vg-fragments.gbz")
        let project = area.appendingPathComponent("Example.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: false)
        try Data(#"{"name":"Example"}"#.utf8).write(to: project.appendingPathComponent("metadata.json"))
        let bundle = try PangenomeBundle.importFile(input, into: project)
        let document = try PangenomeBundle.read(bundle)
        guard case .gbz(let archive) = document.content else { throw PanError("Expected a GBZ project.") }
        return archive
    }

    @MainActor @Test func historyRestoresTheExactWindowBranchAndRepeatedVisit() async throws {
        let area = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(area) }
        let state = GBZState(try importedFixture(in: area))
        state.navigate(reference: "ref", contig: "toy", position: 13, span: 10)
        await state.load(state.generation)
        let original = try #require(state.region)
        let first = try #require(state.selection)
        #expect(!state.canGoBack)
        state.focus(16)
        let second = try #require(state.selection)
        #expect(second.segmentID == first.segmentID)
        #expect(second.stepIndex != first.stepIndex)
        var branch = second
        branch.branch = GFAStep(id: "4", reverse: false)
        state.select(branch)
        state.goBack()
        #expect(state.selection == second)
        state.goBack()
        #expect(state.selection == first)
        #expect(state.position == 13)
        #expect(!state.canGoBack)
        state.goForward()
        state.goForward()
        #expect(state.selection == branch)
        #expect(state.position == 16)
        #expect(state.text == "16")
        #expect(!state.canGoForward)

        state.navigate(reference: "ref", contig: "zeta", position: 1_490, span: 100)
        await state.load(state.generation)
        let other = try #require(state.selection)
        let otherWindow = try #require(state.region)
        #expect(state.track.contig == "zeta")
        state.goBack()
        let cancelled = state.generation
        state.cancel()
        await state.load(cancelled)
        #expect(state.selection == other)
        #expect(state.canGoBack)
        #expect(!state.canGoForward)

        state.goBack()
        await state.load(state.generation)
        #expect(state.region == original)
        #expect(state.position == 16)
        #expect(state.selection == branch)
        #expect(state.canGoForward)
        state.navigate(reference: "ref", contig: "toy", position: 30)
        await state.load(state.generation)
        #expect(state.loadError != nil)
        #expect(state.canGoBack)
        state.goBack()
        #expect(state.loadError == nil)
        #expect(state.region == original)
        #expect(state.selection == branch)
        #expect(state.position == 16)
        #expect(state.canGoForward)
        state.goForward()
        await state.load(state.generation)
        #expect(state.selection == other)
        #expect(state.region == otherWindow)
        state.goBack()
        await state.load(state.generation)
        state.focus(12)
        #expect(!state.canGoForward)
        #expect(state.position == 12)
    }
}
