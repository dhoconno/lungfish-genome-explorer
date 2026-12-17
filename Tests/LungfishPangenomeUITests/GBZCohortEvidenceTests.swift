// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class GBZCohortEvidenceTests: XCTestCase {
    func testSharedCandidatesDistinguishMissingAmbiguousAndConflictingEvidence() {
        var value = GBZCohortLabels.Consensus()
        value.add("., ,")
        XCTAssertEqual(value.group, "No candidates")
        value.add("B, A, B")
        XCTAssertEqual(value.group, "A / B")
        value.add("B, C")
        XCTAssertEqual(value.group, "B")
        value.add("A")
        value.add("B")
        XCTAssertEqual(value.group, "Conflicting")
        XCTAssertEqual(value.count, 4)
    }

    private func fixture(_ contig: String = "toy") throws -> (GBZCohortIndex, Int) {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LungfishIOTests/Resources/Pangenome/vg-fragments.gbz")
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let index = try GBZCohortIndex(GBZGraph(file: file))
        let reference = try XCTUnwrap(index.walks.firstIndex {
            $0.path.contig == contig && $0.path.sample == "ref" && $0.first != 41
        })
        return (index, reference)
    }

    func testBoundaryTrimsSwapOnReverseAndBypassRequiresDisjointGeneNodes() throws {
        let (index, ref) = try fixture()
        let result = try GBZCohortEvidence.query(index: index, reference: ref, range: 12...20, feature: 14...15)
        XCTAssertFalse(result.limited)
        XCTAssertEqual(result.crossings.count, 4)
        XCTAssertEqual(result.crossings.filter(\.bypass).count, 3)
        XCTAssertEqual(result.crossings.filter(\.reverse).map(\.range), [1...6])
        XCTAssertEqual(result.crossings.filter { $0.pathIndex == ref }.map(\.range), [12...20])
        XCTAssertEqual(result.copies.map(\.range), [14...15])
        XCTAssertEqual(result.copies.first?.pathIndex, ref)
        let partial = try GBZCohortEvidence.query(index: index, reference: ref, range: 11...20, feature: 16...19)
        XCTAssertEqual(partial.copies.count, 3)
        XCTAssertEqual(partial.copies.filter(\.reverse).map(\.range), [2...5])
        XCTAssertEqual(partial.copies.filter { $0.pathIndex == ref }.map(\.range), [16...19])
        XCTAssertTrue(partial.crossings.allSatisfy { !$0.bypass })
        let shared = try GBZCohortEvidence.query(index: index, reference: ref, range: 11...20, feature: 14...16)
        XCTAssertEqual(shared.copies.count, 1)
        let skipped = try XCTUnwrap(shared.crossings.first(where: \.bypass))
        XCTAssertEqual(shared.crossings.filter(\.bypass).count, 1)
        XCTAssertEqual(index.walks[skipped.pathIndex].path.phase, 2)
    }

    func testOnlyConsecutiveEndpointsPairAndDuplicatedCopiesSurvive() throws {
        let (index, ref) = try fixture()
        let result = try GBZCohortEvidence.query(index: index, reference: ref, range: 13...20, feature: 13...13)
        XCTAssertEqual(result.crossings.filter { $0.pathIndex == ref }.map(\.range), [16...20])
        XCTAssertEqual(result.copies.filter { $0.pathIndex == ref }.map(\.range), [13...13, 16...16])
        XCTAssertEqual(result.copies.filter(\.reverse).map(\.range), [5...5])
        XCTAssertTrue(result.crossings.allSatisfy { !$0.bypass })
        let ambiguous = try GBZCohortEvidence.query(index: index, reference: ref, range: 13...16, feature: 13...16)
        XCTAssertTrue(ambiguous.crossings.isEmpty)
        XCTAssertEqual(ambiguous.copies.map(\.range), [13...16])
        XCTAssertThrowsError(try GBZCohortEvidence.query(index: index, reference: ref, range: 11...44, feature: nil))
    }

    func testEveryOccurrenceIncludingOverlappingCopies() throws {
        let (index, ref) = try fixture("zeta")
        let result = try GBZCohortEvidence.query(index: index, reference: ref, range: 1001...1520, feature: 1001...1004)
        XCTAssertFalse(result.limited)
        XCTAssertEqual(result.crossings.count, 260)
        XCTAssertEqual(result.crossings.last?.range, 1519...1520)
        XCTAssertEqual(result.copies.count, 259)
        XCTAssertEqual(result.copies.first?.range, 1001...1004)
        XCTAssertEqual(result.copies.last?.range, 1517...1520)
    }
}
