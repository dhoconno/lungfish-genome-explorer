// SPDX-License-Identifier: MIT
import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class GBZTransitPlanTests: XCTestCase {
    private func line(_ ids: [Int]) -> GBZTransitWalk.Line {
        .init(pathIndex: 0, sample: "example", phase: 0, contig: "ctg", fragment: 0,
              reverse: false, isReference: false, entry: GBZPosition(handle: 2, offset: 0),
              steps: ids.map { GFAStep(id: String(abs($0)), reverse: $0 < 0) },
              lengths: ids.map { _ in 10 }, firstTrim: 3, lastTrim: 4, baseCount: 10 * ids.count - 7)
    }

    func testTerminalTrimsAndZeroWidthDetours() throws {
        let walk = GBZTransitWalk(range: 515...547, lines: [
            line([1,2,3,4]), line([1,5,2,3,4]), line([1,3,4]), line([1,-2,3,4])
        ], leftVisits: 4, rightVisits: 4, attempted: 3, reason: nil)
        let plan = try GBZTransitPlan(walk)
        XCTAssertEqual(plan.detours, [[], [7..<7], [7..<17], [7..<17]])
        XCTAssertEqual(plan.lengths, [[], [10], [0], [10]])
    }

    func testRepeatedAndCrossingMatches() throws {
        let ref = line([1,2,3,2,4,5])
        let alt = line([1,2,4,2,3,5])
        let anchors = GBZTransitPlan.chain(GBZTransitPlan.unique(ref.steps), alt.steps)
        XCTAssertEqual(anchors.count, 3)
        XCTAssertFalse(anchors.contains { ref.steps[$0.ref].id == "2" })
        XCTAssertTrue(zip(anchors, anchors.dropFirst()).allSatisfy { $0.ref < $1.ref && $0.alt < $1.alt })
        let walk = GBZTransitWalk(range: 1...53, lines: [ref,alt], leftVisits: 2, rightVisits: 2, attempted: 1, reason: nil)
        let plan = try GBZTransitPlan(walk)
        XCTAssertEqual(53 - plan.detours[1].map(\.count).reduce(0,+) + plan.lengths[1].reduce(0,+), 53)
    }
}
