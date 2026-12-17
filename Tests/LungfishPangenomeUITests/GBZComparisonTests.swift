// SPDX-License-Identifier: MIT

import Foundation
@testable import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class GBZComparisonTests: XCTestCase {
    private func fixture(reference: String = "ref", contig: String = "toy",
                         range: ClosedRange<Int> = 11...20) throws -> (GBZCohortIndex, GBZCohortMap) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LungfishIOTests/Resources/Pangenome/vg-fragments.gbz")
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let index = try GBZCohortIndex(GBZGraph(file: file))
        let track = PanGBZ.Track(reference: reference, contig: contig,
                                first: range.lowerBound, last: range.upperBound)
        let map = try GBZCohortMap.query(index, track: track, range: range, feature: nil)
        return (index, map)
    }

    func testDifferentSignedWalksOfEqualLengthAreDistinctAndReverseComplementsAgree() throws {
        let (index, original) = try fixture()
        var map = original
        map.members.reverse()
        XCTAssertEqual(map.members.map(\.id), ["sample#2", "sample#1", "opposite", "ref"])
        let result = try GBZComparison.make(index: index, map: map)
        XCTAssertFalse(result.limited)
        // Between nodes 1 and 4 the reference contains >2>3>2. The two
        // alternatives >6 and >2 are both one base and have the same anchors.
        XCTAssertEqual(result.blocks.map(\.range), [11...16, 17...20])
        let first = try XCTUnwrap(result.blocks.first)
        XCTAssertEqual(first.cells, [.alternative(1), .alternative(2), .alternative(2), .same])
        XCTAssertEqual(first.evidence.count, map.members.count)
        for call in first.evidence.prefix(3) {
            XCTAssertTrue(call.note?.contains("Path 1 bp · reference 4 bp") == true)
        }
        let last = try XCTUnwrap(result.blocks.last)
        XCTAssertEqual(last.cells, [.same, .same, .same, .same])
    }

    func testPivotReclassifiesWalksOnTheOppositeReference() throws {
        let (index, map) = try fixture(reference: "opposite", range: 1...7)
        let result = try GBZComparison.make(index: index, map: map)
        XCTAssertEqual(map.members.map(\.id), ["opposite", "ref", "sample#1", "sample#2"])
        XCTAssertEqual(result.blocks.map(\.range), [1...2, 3...7])
        let last = try XCTUnwrap(result.blocks.last)
        XCTAssertEqual(last.cells, [.same, .alternative(1), .same, .alternative(2)])
    }

    func testSparseNeighborhoodExposesMissingAndDuplicateAnchors() throws {
        let (index, map) = try fixture(reference: "sample#1", range: 1...3)
        let result = try GBZComparison.make(index: index, map: map)
        XCTAssertEqual(map.members.map(\.id), ["sample#1", "opposite", "ref", "sample#2"])
        let block = try XCTUnwrap(result.blocks.first)
        // The chosen reference and opposite strand use a direct adjacency.
        // The original ref visits node 2 twice. Sample phase 2 never visits it.
        XCTAssertEqual(block.cells, [.same, .same, .multiple, .unresolved])
    }

    func testRepeatedReferenceAndSingleBaseCannotDefineBlocks() throws {
        let (index, map) = try fixture(contig: "zeta", range: 1001...1520)
        XCTAssertTrue(try GBZComparison.make(index: index, map: map).blocks.isEmpty)
        let (tiny, one) = try fixture(range: 12...12)
        XCTAssertTrue(try GBZComparison.make(index: tiny, map: one).blocks.isEmpty)
    }

    func testIncompleteMembershipCannotTurnOffscreenCopiesIntoUniqueAnchors() throws {
        let (index, original) = try fixture()
        var map = original
        map.members.removeLast()
        XCTAssertThrowsError(try GBZComparison.make(index: index, map: map))
    }

    func testCancelledComparisonNeverReturnsPartialCells() async throws {
        let (index, map) = try fixture()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try GBZComparison.make(index: index, map: map)
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }
}

private extension GBZComparisonTests {
    typealias Site = GBZComparison.Boundary

    /// Small signed streams for placement scenarios missing in vg-fragments.
    func site(_ step: Int, _ base: Int, reverse: Bool = false, path: Int = 1, count: Int = 1) -> Site {
        Site(count: count, path: path, contig: "toy", step: step, start: base, end: base, flipped: reverse)
    }

    func evidence(_ row: [Site], _ call: GBZComparison.Cell = .unresolved) -> [GBZComparison.Evidence] {
        // Five intervals between unit-length nodes at 1 and 2,002 flank
        // exactly 2,000 reference bases, with four missing interior anchors.
        let reference = row.indices.map { site($0, 1 + 400 * $0 + ($0 == 5 ? 1 : 0), path: 0) }
        return GBZComparison.explain(row, reference: reference,
                                     cells: Array(repeating: call, count: row.count - 1), mainPath: 1)
    }
}

extension GBZComparisonTests {
    func testUniqueFlanksSummarizeDirectAndNonemptyWalksWithoutCallingInteriorBlocks() {
        let skip = [site(2, 500), Site(), Site(), Site(), Site(), site(3, 501)]
        let direct = evidence(skip)
        XCTAssertEqual(direct.count, 5)
        for value in direct {
            XCTAssertEqual(value.symbol, "↷")
            XCTAssertEqual(value.columns, 0..<5)
            XCTAssertEqual(value.bridge, 2...2001)
            XCTAssertTrue(value.note?.contains("Direct step") == true)
        }
        var replacement = skip
        replacement[5] = site(9, 701)
        let different = evidence(replacement)
        XCTAssertTrue(different.allSatisfy { $0.symbol == "≠" && $0.note?.contains("200 bp") == true })
        XCTAssertTrue(evidence(replacement, .same).allSatisfy { $0.bridge == nil })
        replacement[0] = site(8, 702, reverse: true)
        replacement[5] = site(7, 701, reverse: true)
        XCTAssertTrue(evidence(replacement).allSatisfy { $0.symbol == "↷" && $0.note?.contains("reverse") == true })
    }

    func testNoBridgeAcrossNonuniqueMisorderedOrRemoteFlanks() {
        let start = site(2, 500)
        let invalid = [Site(), site(3, 501, count: 2), site(3, 501, reverse: true),
                       site(3, 501, path: 2), site(1, 499), site(3, 100_502)]
        for end in invalid {
            let row = [start, Site(), Site(), Site(), Site(), end]
            XCTAssertTrue(evidence(row).allSatisfy { $0.bridge == nil && $0.columns == nil })
        }
        let repeated = [start, Site(), site(5, 600, count: 2), Site(), Site(), site(7, 900)]
        XCTAssertTrue(evidence(repeated).allSatisfy { $0.bridge == nil })
        let repeatNote = evidence(repeated)[1].note
        XCTAssertTrue(repeatNote?.contains("Repeated boundary anywhere on this haplotype") == true)
        XCTAssertTrue(repeatNote?.contains("left 0, right 2") == true)
        XCTAssertFalse(start.local(to: site(128_004, 200_000), referenceBases: 80_000))
        XCTAssertTrue(start.local(to: site(128_003, 200_000), referenceBases: 80_000))
    }

    func testNormalizedStepMatchesRetainReversalAndOrderEvidence() {
        let reversed = [site(0, 1), site(1, 2), site(3, 4, reverse: true), site(2, 3, reverse: true),
                        site(4, 5), site(5, 6)]
        let reversedCell = evidence(reversed, .same)[2]
        XCTAssertEqual(reversedCell.symbol, "↶")
        XCTAssertTrue(reversedCell.note?.contains("Reversed relative") == true)
        let moved = [0, 1, 4, 5, 2, 3].map { site($0, $0 + 1) }
        let oneOutlier = [0, 5, 1, 2, 3, 4].map { site($0, $0 + 1) }
        XCTAssertNil(evidence(oneOutlier, .same)[3].symbol)
        let movedCell = evidence(moved, .same)[2]
        XCTAssertEqual(movedCell.symbol, "↗")
        XCTAssertTrue(movedCell.note?.contains("Out of order") == true)
        let mixed = [site(0, 1), site(1, 2), site(3, 4, reverse: true), site(2, 3, reverse: true)]
        XCTAssertTrue(evidence(mixed, .same)[2].note?.contains("direction unclear") == true)
    }

    func testRealArchiveEvidenceMatchesMemberOrderAndKeepsStoredStrand() throws {
        let (index, map) = try fixture()
        let result = try GBZComparison.make(index: index, map: map)
        let opposite = try XCTUnwrap(map.members.firstIndex { $0.id == "opposite" })
        XCTAssertFalse(result.blocks.isEmpty)
        for block in result.blocks {
            XCTAssertEqual(block.evidence.count, block.cells.count)
            let note = try XCTUnwrap(block.evidence[opposite].note)
            XCTAssertTrue(note.contains("reverse") && note.contains("toy"))
            XCTAssertNil(block.evidence[opposite].symbol)
        }
    }
}

extension GBZComparisonTests {
    func testExtraFragmentInEitherStoredDirectionDoesNotRaiseAPlacementWarning() {
        let first = [site(0, 1), site(1, 2), site(2, 3), site(3, 4)]
        let forward = [site(0, 800_000, path: 2), site(1, 800_001, path: 2)]
        let reverse = [site(1, 800_001, reverse: true, path: 2), site(0, 800_000, reverse: true, path: 2)]
        for fragment in [forward, reverse] {
            let notes = evidence(first + fragment, .same)
            XCTAssertTrue(notes.allSatisfy { $0.symbol == nil })
            XCTAssertTrue(notes[3].note?.contains("separate fragments") == true)
            XCTAssertTrue(notes[4].note?.contains("different fragment") == true)
        }
    }

    func testDistantOrderedRunWarnsOnSmallerSideIncludingWhenStoredInReverse() {
        let forward = [0, 1, 2, 3, 4, 5].map { site($0, ($0 < 4 ? 1 : 600_000) + $0) }
        let reverse = forward.reversed().map { site($0.step, $0.start, reverse: true) }
        for row in [forward, reverse] {
            let notes = evidence(row, .same)
            let distant = row[0].flipped ? 0 : 4
            let main = row[0].flipped ? 4 : 0
            XCTAssertNil(notes[main].symbol)
            XCTAssertEqual(notes[distant].symbol, "↗")
            XCTAssertTrue(notes[distant].note?.contains("Far from the main placement") == true)
        }
    }

    func testDistantAndDirectionalTiesWarnWithoutChoosingAWinner() {
        let equalRuns = [site(0, 1), site(1, 2), site(2, 500_000), site(3, 500_001)]
        let placement = evidence(equalRuns, .same)
        for i in [0, 2] {
            XCTAssertEqual(placement[i].symbol, "↗")
            XCTAssertTrue(placement[i].note?.contains("Main placement unclear") == true)
        }
        let tied = [site(0, 1), site(1, 2), site(3, 4, reverse: true), site(2, 3, reverse: true)]
        let directions = evidence(tied, .same)
        for i in [0, 2] {
            XCTAssertEqual(directions[i].symbol, "↗")
            XCTAssertTrue(directions[i].note?.contains("direction unclear") == true)
        }
    }

    func testOneBlockDirectJoinRetainsReferenceLengthAndDoesNotMergeColumns() {
        let cases = [[site(0, 101), site(1, 102)],
                     [site(1, 102, reverse: true), site(0, 101, reverse: true)]]
        for pair in cases {
            let direct = evidence(pair, .alternative(1))[0]
            XCTAssertEqual(direct.symbol, "↷")
            XCTAssertTrue(direct.note?.contains("Path 0 bp · reference 399 bp") == true)
            XCTAssertNil(direct.columns)
            XCTAssertNil(direct.bridge)
        }
        let other = evidence([site(0, 101), site(2, 502)], .alternative(1))[0]
        XCTAssertNil(other.symbol)
        XCTAssertTrue(other.note?.contains("Path 400 bp · reference 399 bp") == true)
        let same = GBZComparison.explain(cases[0], reference: cases[0], cells: [.same], mainPath: 1)
        XCTAssertNil(same.first?.symbol)
    }
}
