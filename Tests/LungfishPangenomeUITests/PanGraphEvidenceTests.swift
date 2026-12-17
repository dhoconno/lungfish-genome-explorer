// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import Testing

struct PanGraphEvidenceTests {
    private func read(_ source: String) throws -> GFAGraph {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gfa")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try GFAGraph.read(url, panSNDelimiter: "#")
    }

    private let mixed = """
    H\tVN:Z:1.2\tRS:Z:ref
    S\ta\tA
    S\tb\tC
    S\tc\tG
    S\tt\tT
    L\ta\t+\tb\t-\t0M
    L\ta\t+\tc\t+\t0M
    J\ta\t+\tt\t+\t10
    W\tref\t1\tchr\t5000000\t5000002\t>a<b
    W\tref\t1\tchr\t5000010\t5000012\t>a<b
    W\tref\t2\tchr\t0\t2\t>a>c
    W\tref\t3\tchr\t0\t1\t>a
    W\talt\t1\tchr\t0\t2\t>b<a
    W\tref\t1\tchr\t5000020\t5000022\t>b<a
    P\tunknown\ta+,b-\t0M
    P\tgap#5#chr\ta+;t+\t10J
    P\tother#1#chr\tc-,a-\t0M
    P\tterminal#1#chr\ta-\t*
    P\tunrelated\tt+\t*
    """

    @Test func junctionDenominatorsGroupFragmentsAndKeepUnknownRecordsSeparate() async throws {
        let data = try read(mixed)
        let branch = GFAStep(id: "b", reverse: true)
        let key = PanSelection(segmentID: "a", branch: branch)
        let view = try await PangenomeGraphSnapshot.query(data, key)
        let counts = view.evidence
        let totals = try await PangenomeGraphTotals.query(data)
        #expect(totals.referenceCount == 1)
        #expect(view.references == ["ref"])
        #expect(counts.exact.referenceSamples == 1)
        #expect(counts.exact.referenceHaplotypes == 1)
        #expect(counts.eligible.referenceHaplotypes == 2)
        #expect(view.matches == data.support(key))
        #expect(view.matchingHaplotypes == ["ref#1"])
        #expect(view.matchingSamples == ["ref"])
        #expect(view.branchRecords[branch] == 3)
        #expect(counts.exact.records == 3)
        #expect(counts.exact.unnamed == 1)
        #expect(counts.eligible.records == 4)
        #expect(counts.eligible.samples == 1)
        #expect(counts.eligible.haplotypes == 2)
        #expect(counts.opposite.records == 2)
        #expect(counts.oppositeHaplotypes == ["alt#1", "ref#1"])
        #expect(counts.oppositeEligible.samples == 3)
        #expect(counts.either.records == 5)
        #expect(counts.either.samples == 2)
        #expect(counts.either.haplotypes == 2)
        #expect(counts.eitherEligible.records == 7)
        #expect(counts.eitherEligible.samples == 3)
        #expect(counts.eitherEligible.haplotypes == 4)
        #expect(view.recordedHere == 6)
        #expect(view.comparisons.count == 6)
        #expect(view.comparisons.allSatisfy { [0, 1, 2, 3, 6, 7].contains($0) })
        let tsv = try data.evidenceTSV(key)
        #expect(tsv.split(separator: "\n").count == 4)
        #expect(!tsv.contains("alt#1"))
    }

    @Test func reversingTheDisplaySwapsDirectAndComplementaryEvidence() async throws {
        let data = try read(mixed)
        let key = PanSelection(segmentID: "a", reverse: true, branch: GFAStep(id: "b", reverse: true),
                               segmentReverse: true)
        let inspector = try await PangenomeGraphSnapshot.query(data, key, canvas: false)
        #expect(inspector.matches == data.support(key))
        #expect(inspector.matchingRecords == 2)
        #expect(inspector.matchingSamples == ["alt", "ref"])
        #expect(inspector.evidence.opposite.records == 3)
        #expect(inspector.evidence.opposite.unnamed == 1)
        #expect(inspector.evidence.eitherEligible.records == 7)
        let canvas = try await PangenomeGraphSnapshot.query(data, key, inspector: false)
        #expect(canvas.comparisons == [4, 8, 5, 9])
        #expect(canvas.recordedHere == 4)
        #expect(canvas.branchRecords[GFAStep(id: "b", reverse: true)] == 2)
    }

    @Test func walkFragmentCoordinatesAreInSourceOrderWithExplicitOffset() async throws {
        let data = try read(mixed)
        for reverse in [false, true] {
            let key = PanSelection(pathIndex: 0, stepIndex: 1, segmentID: "b", reverse: reverse)
            let snapshot = try await PangenomeGraphSnapshot.query(data, key)
            #expect(snapshot.offset == 1)
            #expect(snapshot.contigBase(on: data.paths[0]) == 5_000_002)
        }
        let unknown = try read("S\ta\tA\nW\tref\t0\tchr\t*\t*\t>a\n")
        let snapshot = try await PangenomeGraphSnapshot.query(unknown, unknown.initialSelection)
        #expect(snapshot.contigBase(on: unknown.paths[0]) == nil)
        #expect(snapshot.references.isEmpty)
    }

    @Test func rareRouteSurvivesTheTwelveRowLimitWithoutUnrelatedPadding() async throws {
        let source = """
        S\ta\tA
        S\tb\tC
        S\tc\tG
        L\ta\t+\tb\t+\t0M
        L\ta\t+\tc\t+\t0M

        """
        let common = (0..<50).map { "P\tcommon\($0)\ta+,b+\t0M\n" }.joined()
        let data = try read(source + common + "P\trare\ta+,c+\t0M\nP\tunrelated\tb+\t*\n")
        let view = try await PangenomeGraphSnapshot.query(data, data.initialSelection, inspector: false)
        #expect(view.comparisons.count == 12)
        #expect(view.recordedHere == 51)
        #expect(view.comparisons.prefix(2).elementsEqual([0, 50]))
        #expect(!view.comparisons.contains(51))
        #expect(view.alternatives(in: data).first?.id == 50)
    }

    @Test func selfComplementaryPairCountsOneRecordDespiteTwoOrientations() async throws {
        let data = try read("S\ta\tA\nL\ta\t+\ta\t-\t0M\nP\tsample#1#chr\ta+,a-\t0M\n")
        let key = PanSelection(segmentID: "a", branch: GFAStep(id: "a", reverse: true))
        let view = try await PangenomeGraphSnapshot.query(data, key)
        #expect(view.evidence.repeatedRecords == 1)
        #expect(view.evidence.exact.records == 1)
        #expect(view.evidence.opposite.records == 1)
        #expect(view.evidence.either.records == 1)
        #expect(view.evidence.eitherEligible.haplotypes == 1)
    }
}
