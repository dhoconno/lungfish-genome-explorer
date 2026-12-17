// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class SubwayRoutesTests: XCTestCase {
    private func graph(_ source: String) throws -> GFAGraph {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gfa")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try GFAGraph.read(url)
    }

    func testNormalizeTheOppositeStrandAndFollowItsExactSource() throws {
        let data = try graph("""
        S\ta\tAC
        S\tb\tG
        S\tc\tA
        L\ta\t+\tb\t-\t0M
        L\tb\t-\tc\t+\t0M
        P\tforward\ta+,b-,c+\t*
        P\topposite\tc-,b+,a-\t*
        """)
        let key = PanSelection(pathIndex: 1, stepIndex: 1, segmentID: "b", reverse: true)
        let map = try SubwayRoutes.make(data, key)
        XCTAssertEqual(map.visits, 2)
        XCTAssertEqual(map.omitted, 0)
        XCTAssertEqual(map.routes.count, 1)
        let lane = try XCTUnwrap(map.routes.first)
        XCTAssertTrue(lane.followed)
        XCTAssertTrue(lane.reverse)
        XCTAssertEqual(lane.pathIndex, 1)
        XCTAssertEqual(lane.center, 1)
        XCTAssertEqual(lane.count, 2)
        XCTAssertEqual(lane.steps.map(\.label), ["a+", "b-", "c+"])
        for column in lane.steps.indices {
            let selection = lane.target(at: column)
            XCTAssertEqual(selection.stepIndex, 2 - column)
            XCTAssertEqual(selection.pathIndex, 1)
            XCTAssertEqual(data.focus(selection), lane.steps[column])
        }
    }

    func testRepeatedSegmentKeepsDifferentCentersEvenOnTheSameWalk() throws {
        let data = try graph("""
        S\ta\tT
        S\tb\tC
        L\ta\t+\tb\t+\t0M
        L\tb\t+\ta\t+\t0M
        P\tloop\ta+,b+,a+\t*
        """)
        let key = PanSelection(pathIndex: 0, stepIndex: 2, segmentID: "a")
        let map = try SubwayRoutes.make(data, key)
        XCTAssertEqual(map.visits, 2)
        XCTAssertEqual(map.routes.map(\.center), [2, 0])
        XCTAssertEqual(map.routes.map(\.followed), [true, false])
        XCTAssertEqual(map.routes.map { $0.target(at: $0.center).stepIndex }, [2, 0])
    }

    func testJumpsAndUntraversedLinksNeverCreateRoutes() throws {
        let data = try graph("""
        H\tVN:Z:1.2
        S\ta\tA
        S\tb\tC
        S\tc\tG
        S\tx\tT
        L\ta\t+\tb\t+\t0M
        L\tb\t+\tx\t+\t0M
        J\tb\t+\tc\t+\t10
        P\tgap\ta+,b+;c+\t0M,10J
        """)
        let before = try SubwayRoutes.make(data, PanSelection(segmentID: "b"))
        XCTAssertEqual(before.routes.first?.steps.map(\.label), ["a+", "b+"])
        let after = try SubwayRoutes.make(data, PanSelection(segmentID: "c"))
        XCTAssertEqual(after.routes.first?.steps.map(\.label), ["c+"])
        let reverse = try SubwayRoutes.make(data, PanSelection(segmentID: "b", reverse: true))
        XCTAssertEqual(reverse.routes.first?.steps.map(\.label), ["b-", "a-"])
        let unused = try SubwayRoutes.make(data, PanSelection(segmentID: "x"))
        XCTAssertTrue(unused.routes.isEmpty)
        XCTAssertEqual(unused.visits, 0)
        XCTAssertEqual(unused.omitted, 0)
    }

    func testWindowExtendsFiveStepsInEitherDirection() throws {
        let segments = (0...12).map { "S\tn\($0)\tC\n" }.joined()
        let edges = (0..<12).map { "L\tn\($0)\t+\tn\($0 + 1)\t+\t0M\n" }.joined()
        let steps = (0...12).map { "n\($0)+" }.joined(separator: ",")
        let data = try graph(segments + edges + "P\tchain\t" + steps + "\t*\n")
        for reverse in [false, true] {
            let key = PanSelection(pathIndex: 0, stepIndex: 6, segmentID: "n6", reverse: reverse)
            let lane = try XCTUnwrap(SubwayRoutes.make(data, key).routes.first)
            XCTAssertEqual(lane.left, .more)
            XCTAssertEqual(lane.right, .more)
            XCTAssertEqual(lane.center, 5)
            XCTAssertEqual(lane.steps.count, 11)
            for i in lane.steps.indices {
                let target = lane.target(at: i)
                XCTAssertEqual(target.stepIndex, reverse ? 11 - i : 1 + i)
                XCTAssertEqual(data.focus(target), lane.steps[i])
            }
        }
    }

    func testReversingFocusRetainsCountsWhenRoutesDifferFourStepsAway() throws {
        let segments = ["a", "b", "c", "d", "e", "f", "h", "x"].map { "S\t\($0)\tC\n" }.joined()
        let data = try graph(segments + """
        L\ta\t+\tb\t+\t0M
        L\tx\t-\tb\t+\t0M
        L\tb\t+\tc\t+\t0M
        L\tc\t+\td\t+\t0M
        L\td\t+\th\t+\t0M
        L\th\t+\te\t+\t0M
        L\te\t+\tf\t+\t0M
        P\tone\ta+,b+,c+,d+,h+,e+,f+\t*
        P\ttwo\tf-,e-,h-,d-,c-,b-,a-\t*
        P\tthree\tx-,b+,c+,d+,h+,e+,f+\t*
        """)
        let forward = try SubwayRoutes.make(data, PanSelection(segmentID: "h"))
        let reverse = try SubwayRoutes.make(data, PanSelection(segmentID: "h", reverse: true))
        XCTAssertEqual(forward.routes.map(\.count), [2, 1])
        XCTAssertEqual(reverse.routes.map(\.count), [2, 1])
        for (a, b) in zip(forward.routes, reverse.routes) {
            XCTAssertEqual(b.steps, a.steps.reversed().map { GFAStep(id: $0.id, reverse: !$0.reverse) })
            XCTAssertEqual(b.center, a.steps.count - 1 - a.center)
        }
    }

    func testReferenceNamesRequireAnExactHeaderAndContributingSample() throws {
        let data = try graph("""
        H\tVN:Z:1.2\tRS:Z:ref2 ref1 absent
        S\ta\tC
        S\tb\tG
        S\tc\tA
        L\ta\t+\tb\t+\t0M
        L\ta\t+\tc\t+\t0M
        W\tother\t1\tchr\t0\t2\t>a>b
        W\tref1\t1\tchr\t0\t2\t>a>b
        W\tref1\t2\tchr\t0\t2\t>a>b
        W\tref2\t1\tchr\t0\t2\t<b<a
        W\tref10\t1\tchr\t0\t2\t>a>c
        """)
        let map = try SubwayRoutes.make(data, data.initialSelection)
        XCTAssertEqual(map.routes.map(\.count), [4, 1])
        XCTAssertEqual(map.routes.map(\.haplotypeCount), [1, 1])
        XCTAssertEqual(map.routes.map(\.left), [.end, .end])
        XCTAssertEqual(map.branchCopies[GFAStep(id: "b", reverse: false)], 1)
        XCTAssertEqual(map.branchReferences[GFAStep(id: "b", reverse: false)], ["ref1", "ref2"])
        XCTAssertEqual(map.routes.map(\.referenceNames), [["ref1", "ref2"], []])
        XCTAssertEqual(map.catalog.map(\.referenceVisits), [["ref1": 2, "ref2": 1], [:]])
        XCTAssertEqual(map.catalog.map(\.repeatedRecordVisits), [0, 0])
    }

    func testRareBranchSurvivesManyDistinctRoutesWithExactCounts() throws {
        var source = "S\th\tT\nS\ta\tC\nS\tz\tC\nL\th\t+\ta\t+\t0M\nL\th\t+\tz\t+\t0M\n"
        for i in 0..<530 {
            source += "S\tb\(i)\tA\nL\ta\t+\tb\(i)\t+\t0M\nP\tp\(i)\th+,a+,b\(i)+\t*\n"
        }
        source += "P\tmore\th+,a+,b3+\t*\nP\trare\th+,z+\t*\nP\trare2\th+,z+\t*\n"
        let data = try graph(source)
        let key = PanSelection(pathIndex: 529, stepIndex: 0, segmentID: "h", branch: GFAStep(id: "z", reverse: false))
        let map = try SubwayRoutes.make(data, key)
        XCTAssertEqual(map.visits, 533)
        XCTAssertEqual(map.omitted, 525)
        XCTAssertFalse(map.catalogueComplete)
        XCTAssertLessThanOrEqual(map.catalog.count, 520)
        XCTAssertEqual(map.catalog.count, 514)
        XCTAssertEqual(map.uncataloguedVisits, 17)
        XCTAssertEqual(map.catalog.reduce(0) { $0 + $1.count } + map.uncataloguedVisits, map.visits)
        XCTAssertEqual(map.catalog.filter { $0.displayLine == nil }.reduce(0) { $0 + $1.count }
                       + map.uncataloguedVisits, map.omitted)
        XCTAssertEqual(map.routes.map(\.count), [1, 2, 2, 1, 1, 1])
        XCTAssertEqual(map.routes.map(\.pathIndex), [529, 531, 3, 0, 1, 2])
        let withoutBranch = try SubwayRoutes.make(data, PanSelection(segmentID: "h"))
        XCTAssertEqual(withoutBranch.routes.prefix(2).map { $0.steps[1].id }, ["a", "z"])
    }

    func testTooManyVisitsReportsOmissionsInsteadOfPartialCounts() throws {
        let count = 131_073
        let steps = Array(repeating: "a+", count: count).joined(separator: ",")
        let data = try graph("S\ta\tA\nL\ta\t+\ta\t+\t0M\nP\tbusy\t" + steps + "\t*\n")
        let map = try SubwayRoutes.make(data, data.initialSelection)
        XCTAssertTrue(map.routes.isEmpty)
        XCTAssertEqual(map.visits, count)
        XCTAssertEqual(map.omitted, count)
        XCTAssertTrue(map.catalog.isEmpty)
        XCTAssertFalse(map.catalogueComplete)
        XCTAssertEqual(map.uncataloguedVisits, count)
    }

    func testCatalogCanPromoteAnOppositeStrandWithoutReassigningSurvivingSlots() throws {
        var source = "S\th\tA\n"
        for i in 0..<8 {
            source += "S\tn\(i)\tG\nL\th\t+\tn\(i)\t+\t0M\n"
            let steps = i == 7 ? "n7-,h-" : "h+,n\(i)+"
            source += "P\tp\(i)\t\(steps)\t*\n"
        }
        source += "P\tmore\th+,n2+\t*\n"
        let data = try graph(source)
        let map = try SubwayRoutes.make(data, data.initialSelection)
        XCTAssertTrue(map.catalogueComplete)
        XCTAssertEqual(map.uncataloguedVisits, 0)
        XCTAssertEqual(map.omitted, 2)
        XCTAssertEqual(map.catalog.map(\.pathIndex), [2, 0, 1, 3, 4, 5, 6, 7])
        XCTAssertEqual(map.catalog.map(\.displayLine), [2, 1, 3, 4, 5, 6, nil, nil])
        let hidden = try XCTUnwrap(map.catalog.last)
        let target = hidden.target(at: hidden.center)
        XCTAssertTrue(target.reverse)
        XCTAssertEqual(target.stepIndex, 1)
        XCTAssertEqual(target.pathIndex, 7)
        let promoted = try SubwayRoutes.make(data, target, preserving: map.routes)
        XCTAssertEqual(promoted.catalog.map(\.steps), map.catalog.map(\.steps))
        XCTAssertEqual(promoted.catalog.map(\.displayLine), [2, 1, 3, 4, 5, nil, nil, 6])
        XCTAssertEqual(promoted.routes.map(\.displayLine), [1, 2, 3, 4, 5, 6])
        let chosen = try XCTUnwrap(promoted.routes.last)
        XCTAssertTrue(chosen.followed)
        XCTAssertEqual(chosen.target(at: chosen.center), target)
    }

    func testCatalogCountsRepeatedRecordVisitsOnlyWithinTheSameSignature() throws {
        let walk = String(repeating: ">a", count: 13)
        let data = try graph("""
        H\tVN:Z:1.2\tRS:Z:ref
        S\ta\tA
        L\ta\t+\ta\t+\t0M
        W\tref\t0\tchr\t0\t13\t\(walk)
        W\tref\t0\tchr\t20\t33\t\(walk)
        """)
        let map = try SubwayRoutes.make(data, PanSelection(pathIndex: 1, stepIndex: 7, segmentID: "a"))
        XCTAssertEqual(map.catalog.count, 11)
        let internalVisits = try XCTUnwrap(map.catalog.first)
        XCTAssertEqual(internalVisits.count, 6)
        XCTAssertEqual(internalVisits.repeatedRecordVisits, 4)
        XCTAssertEqual(internalVisits.referenceVisits, ["ref": 6])
        XCTAssertTrue(internalVisits.followed)
        XCTAssertEqual(internalVisits.pathIndex, 1)
        XCTAssertEqual(internalVisits.stepIndex, 7)
        XCTAssertTrue(map.catalog.dropFirst().allSatisfy { $0.count == 2 && $0.repeatedRecordVisits == 0 })
    }

    func testFollowedGroupBeyondCapIncludesEarlierOccurrencesAndStableCatalogRank() throws {
        var source = "S\th\tT\nS\ta\tC\nL\th\t+\ta\t+\t0M\n"
        for i in 0..<515 {
            source += "S\tb\(i)\tA\nL\ta\t+\tb\(i)\t+\t0M\nP\tp\(i)\th+,a+,b\(i)+\t*\n"
        }
        source += "P\tchosen\th+,a+,b513+\t*\n"
        let data = try graph(source)
        let key = PanSelection(pathIndex: 515, stepIndex: 0, segmentID: "h")
        let map = try SubwayRoutes.make(data, key)
        XCTAssertEqual(map.catalog.count, 513)
        XCTAssertEqual(map.uncataloguedVisits, 2)
        XCTAssertEqual(map.catalog.first?.count, 2)
        XCTAssertEqual(map.routes.first?.pathIndex, 515)
        XCTAssertEqual(map.routes.first?.count, 2)
    }
}
