// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import SwiftUI
import Testing

struct PangenomeGraphViewTests {
    private func graph(_ source: String, delimiter: String? = nil) throws -> GFAGraph {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gfa")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try GFAGraph.read(url, panSNDelimiter: delimiter)
    }

    private let repeatSource = """
    H\tVN:Z:1.0
    S\ta\tAC
    S\tb\tGA
    S\tc\tTT
    S\tisolated\tG
    L\ta\t+\tb\t+\t0M
    L\tb\t+\ta\t+\t0M
    L\ta\t+\tc\t+\t0M
    L\tb\t+\tc\t+\t0M
    P\tplant#1#ctgA\ta+,b+,a+,c+\t0M,0M,0M
    P\tplant#2#ctgB\ta+,c+\t0M
    P\tplant#3#ctgC\ta+,b+,c+\t0M,0M
    P\tplant#4#ctgD\ta+,c+\t0M
    """

    @Test func repeatSelectionKeepsTheChosenVisitAndCountsPathsSeparately() async throws {
        let data = try graph(repeatSource)
        let key = PanSelection(pathIndex: 0, stepIndex: 2, segmentID: "a")
        let view = try await PangenomeGraphSnapshot.query(data, key)
        #expect(view.matches.count == 5)
        #expect(view.matchingRecords == 4)
        #expect(view.matchingSamples.isEmpty)
        #expect(view.centers[0] == 2)
        #expect(view.offset == 4)
        #expect(view.anchorBases == "ACGAACTT")
        #expect(view.incoming.map(\.endpoint.label) == ["b+"])
        #expect(view.outgoing.map(\.endpoint.label) == ["b+", "c+"])
        let search = PangenomeGraphSearch(paths: false, text: "ISOLATED")
        let hits = try await search.results(data)
        #expect(hits == [3])
        let empty = try await PangenomeGraphSnapshot.query(data, .init(segmentID: "isolated"))
        #expect(empty.matches.isEmpty)
        #expect(empty.incoming.isEmpty)
        #expect(empty.outgoing.isEmpty)
    }

    @Test func branchHighlightsOnlyMatchingPairs() async throws {
        let data = try graph(repeatSource, delimiter: "#")
        let next = GFAStep(id: "b", reverse: false)
        let view = try await PangenomeGraphSnapshot.query(data, .init(segmentID: "a", branch: next))
        #expect(view.matchingRecords == 2)
        #expect(view.matchingSamples == ["plant"])
        #expect(view.highlights(data.paths[0], step: 0))
        #expect(view.highlights(data.paths[0], step: 1))
        #expect(!view.highlights(data.paths[0], step: 2))
        #expect(!view.highlights(data.paths[1], step: 0))
    }

    @Test func reversedWalkInvertsTheLinksAndKeepsSourcePositions() async throws {
        let data = try graph("""
        H\tVN:Z:1.1
        S\ta\tAC
        S\tb\tGA
        S\tc\tTT
        L\ta\t+\tb\t-\t0M
        L\tb\t-\tc\t+\t0M
        L\ta\t+\tc\t+\t0M
        W\tsampleA\t1\tchrToy\t0\t6\t>a<b>c
        W\tsampleA\t2\tchrToy\t0\t4\t>a>c
        """)
        let totals = try await PangenomeGraphTotals.query(data)
        let centered = try await PangenomeGraphSnapshot.query(
            data, PanSelection(segmentID: "b", segmentReverse: true)
        )
        #expect(centered.matchingRecords == 1)
        #expect(centered.focus.label == "b-")
        #expect(centered.bases == "TC")
        #expect(data.paths.map(\.comparisonLabel) == ["sampleA#1", "sampleA#2"])
        #expect(totals.walks == 2)
        #expect(totals.samples == 1)
        let key = PanSelection(pathIndex: 0, stepIndex: 1, segmentID: "b", reverse: true)
        let view = try await PangenomeGraphSnapshot.query(data, key)
        #expect(view.focus.label == "b+")
        #expect(view.offset == 2)
        #expect(view.bases == "GA")
        #expect(view.anchorBases == "AAGAGT")
        #expect(view.incoming.map(\.endpoint.label) == ["c-"])
        #expect(view.outgoing.map(\.endpoint.label) == ["a-"])
        #expect(view.matchingRecords == 1)
        #expect(view.matchingSamples == ["sampleA"])
    }

    @Test func topologyDoesNotImplyTraversals() async throws {
        let data = try graph("S\tx\tAC\nS\ty\tGT\nL\tx\t+\ty\t+\t0M\n")
        let view = try await PangenomeGraphSnapshot.query(data, data.initialSelection)
        #expect(view.comparisons.isEmpty)
        #expect(view.matches.isEmpty)
        #expect(view.outgoing.map(\.endpoint.label) == ["y+"])
    }

    @Test func longPathsClipWithoutMovingTheVisit() {
        #expect(PangenomeGraphSnapshot.window(count: 40, center: 15, reverse: true, limit: 5)
                == [17, 16, 15, 14, 13])
        #expect(PangenomeGraphSnapshot.window(count: 40, center: 39, reverse: false, limit: 3)
                == [37, 38, 39])
        #expect(PangenomeGraphSnapshot.window(count: 2, center: 0, reverse: false, limit: 3) == [0, 1])
    }

    @MainActor
    @Test func keyboardStepsThroughAnImportedPath() async throws {
        _ = NSApplication.shared
        let data = try graph(repeatSource)
        var key = data.initialSelection
        let selection = Binding(get: { key }, set: { key = $0 })
        let host = NSHostingController(rootView: PangenomeGraphView(graph: data, selection: selection))
        host.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 560),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderBack(nil)
        defer { window.orderOut(nil); window.close() }

        let arrow = String(try #require(UnicodeScalar(NSRightArrowFunctionKey)))
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command, .option, .function, .numericPad],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 124
        ))
        // The selection snapshot arrives off the main actor. Dispatch once the button exists.
        for _ in 0..<100 {
            host.view.layoutSubtreeIfNeeded()
            if host.view.performKeyEquivalent(with: event) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(key.pathIndex == 0)
        #expect(key.stepIndex == 1)
        #expect(key.segmentID == "b")
    }

    @MainActor
    @Test func nativeWindowFitsMinimumWidth() throws {
        let data = try graph(repeatSource)
        let hosting = NSHostingView(rootView: PangenomeGraphView(graph: data, selection: .constant(data.initialSelection)))
        hosting.frame = NSRect(x: 0, y: 0, width: 930, height: 520)
        hosting.layoutSubtreeIfNeeded()
        #expect(hosting.fittingSize.width <= 930)
    }
}

extension PangenomeGraphViewTests {
    @Test func componentsKeepPathlessCyclesAndExcludeScaffoldJumps() async throws {
        let data = try graph(repeatSource + "\n" + """
        S\tx\tA
        S\ty\tC
        L\tx\t+\ty\t+\t0M
        L\ty\t+\tx\t+\t0M
        J\ta\t+\tx\t+\t50
        """)
        let result = try await GraphComponents.query(data)
        #expect(result.groups.map(\.count) == [3,1,2])
        #expect(result.groups.map { data.segments[$0.first].id } == ["a","isolated","x"])
        #expect(result.pathless == [1,2])
    }
}

extension PangenomeGraphViewTests {
    @Test func anchorRemainsSelectableBeyondEdgeBudget() async throws {
        let links = (0..<100).map { "S\tn\($0)\tT\nL\th\t+\tn\($0)\t+\t0M\n" }.joined()
        let data = try graph("S\th\tAC\nS\tz\tGG\n" + links + "L\th\t+\tz\t+\t0M\nP\tp\th+,z+\t0M\n")
        var state = data.initialSelection
        let result = try await PangenomeGraphSnapshot.query(data, state)
        #expect(result.clippedEdges)
        #expect(result.outgoing.first?.endpoint.label == "z+")
        state.branch = GFAStep(id: "z", reverse: false)
        #expect(data.accepts(state))
        #expect(data.support(state).count == 1)
        #expect(try data.evidenceTSV(state).contains("h+\tz+"))
    }
}

extension PangenomeGraphViewTests {
    @Test func separateRecordedPairsFromUntraversedTopology() async throws {
        let data = try graph(repeatSource + "\nL\ta\t+\tisolated\t+\t0M\n")
        let view = try await PangenomeGraphSnapshot.query(data, data.initialSelection)
        #expect(view.branchRecords[GFAStep(id: "b", reverse: false)] == 2)
        #expect(view.branchRecords[GFAStep(id: "c", reverse: false)] == 3)
        #expect(view.branchRecords[GFAStep(id: "isolated", reverse: false)] == nil)
        #expect(view.outgoing.contains { $0.endpoint.id == "isolated" })
    }

    @Test func omittedWarningsDoNotHideContainmentOrJumpConflicts() throws {
        let text = (0..<500).map { "S\ts\($0)\t*\n" }.joined()
        let data = try graph(text + "S\tk\tAC\nC\tk\t+\ts0\t+\t0\t1M\n")
        #expect(data.warningCount == 501)
        #expect(data.warnings.count < data.warningCount)
        #expect(data.warnings.contains { $0.contains("Containment") })
        let jump = try graph("H\tVN:Z:1.2\nS\ta\tAC\nS\tb\tGT\nJ\ta\t+\tb\t+\t100\nP\tp\ta+;b+\t999J\n")
        #expect(jump.jumpCount == 1)
        #expect(jump.paths.first?.issue?.contains("conflicting distances") == true)
        #expect(jump.paths.first?.length == nil)
    }
}

extension PangenomeGraphViewTests {
    @Test func compareBetweenFlanksInBothDirectionsAndRespectRepeats() async throws {
        let data = try graph("""
        S\ta\tA
        S\tb\tCA
        S\tc\tGTTA
        L\ta\t+\tb\t-\t0M
        L\tb\t-\tc\t+\t0M
        L\ta\t+\tc\t+\t0M
        P\tlong\ta+,b-,c+\t*
        P\tshort\ta+,c+\t*
        """)
        for reverse in [false, true] {
            let state = PanSelection(pathIndex: 0, stepIndex: reverse ? 2 : 0, segmentID: reverse ? "c" : "a",
                                     reverse: reverse)
            let result = try await PangenomeGraphSnapshot.query(data, state)
            let item = try #require(result.alternatives(in: data).first)
            #expect(item.rejoin?.label == (reverse ? "a-" : "c+"))
            #expect(item.anchorDistance == 2)
            #expect(item.otherDistance == 0)
        }
        let repeated = try graph("""
        S\ta\tAC
        S\tb\tTT
        S\tc\tGT
        L\ta\t+\tb\t+\t0M
        L\tb\t+\tc\t+\t0M
        L\tc\t+\tc\t+\t0M
        L\ta\t+\tc\t+\t0M
        P\tfirst\ta+,b+,c+,c+\t*
        P\tsecond\ta+,c+\t*
        """)
        let result = try await PangenomeGraphSnapshot.query(repeated, repeated.initialSelection)
        let item = try #require(result.alternatives(in: repeated).first)
        #expect(item.rejoin == nil)
        #expect(item.explanation.contains("ambiguous"))
    }

    @Test func preserveUnknownExtensionWithoutMakingANewEdge() throws {
        let data = try graph("S\ta\tAC\nX\tproducer-specific\n")
        #expect(data.links.isEmpty)
        #expect(data.warnings.contains { $0.contains("Line 2") && $0.contains("Unsupported X") })
        #expect(data.warningCount == 1)
    }
}
