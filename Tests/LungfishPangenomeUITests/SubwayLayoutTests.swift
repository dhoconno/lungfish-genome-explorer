// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class SubwayLayoutTests: XCTestCase {
    private func line(_ labels: [String], center: Int) -> SubwayRoutes.Route {
        let steps = labels.map { GFAStep(id: String($0.dropLast()), reverse: $0.hasSuffix("-")) }
        return SubwayRoutes.Route(steps: steps, center: center, count: 1, pathIndex: 0,
                                  stepIndex: center, reverse: false, followed: false)
    }

    func testDetoursRejoinOnBothFlanksWithBypassOnlyOnShorterLine() {
        let straight = line(["a+", "h+", "b+"], center: 1)
        let detour = line(["a+", "x-", "h+", "y+", "z+", "b+"], center: 2)
        for routes in [[straight, detour], [detour, straight]] {
            let layout = SubwayLayout(routes)
            let shortLane = routes[0].center == 1 ? 0 : 1
            XCTAssertEqual(layout.center, 2)
            XCTAssertEqual(layout.columns.map { $0.stations.map(\.step.label) },
                           [["a+"], ["x-"], ["h+"], ["y+"], ["z+"], ["b+"]])
            XCTAssertEqual(layout.columns.map(\.bypass), [[], [shortLane], [], [shortLane], [shortLane], []])
            XCTAssertEqual(layout.columns.compactMap { $0.ordinals[shortLane] }, [0, 1, 2])
            XCTAssertEqual(layout.columns.filter { $0.stations.first?.lanes == [0, 1] }.count, 3)
        }
    }

    func testOppositeOrientationsAreDifferentStationsAndNeverCollapseRepeats() {
        let first = line(["h+", "r+", "r+", "d+"], center: 0)
        let second = line(["h+", "r-", "r+", "d+"], center: 0)
        let layout = SubwayLayout([first, second])
        XCTAssertEqual(layout.columns.map { $0.stations.map(\.step.label) },
                       [["h+"], ["r+", "r-"], ["r+"], ["d+"]])
        XCTAssertEqual(layout.columns.map { $0.stations.map(\.lanes) },
                       [[[0, 1]], [[0], [1]], [[0, 1]], [[0, 1]]])
        XCTAssertEqual(first.nextStep?.label, "r+")
        XCTAssertEqual(second.nextStep?.label, "r-")
    }

    func testRepeatedFocusAnchorsTheChosenVisitWithoutExtendingEnds() {
        let first = line(["h+", "b+", "h+"], center: 0)
        let last = line(["h+", "b+", "h+"], center: 2)
        let singleton = line(["h+"], center: 0)
        let layout = SubwayLayout([first, last, singleton])
        XCTAssertEqual(layout.center, 2)
        XCTAssertEqual(layout.columns.map(\.ordinals), [
            [1: 0], [1: 1], [0: 0, 1: 2, 2: 0], [0: 1], [0: 2],
        ])
        XCTAssertTrue(layout.columns.allSatisfy { $0.bypass.isEmpty })
        XCTAssertNil(last.nextStep)
        XCTAssertNil(singleton.nextStep)
    }

    func testMixedBranchesPreserveEveryVisitAndItsOriginalOrder() {
        let routes = [
            line(["a+", "h-", "x+", "b-", "d+"], center: 1),
            line(["h-", "b-", "d+"], center: 0),
            line(["a+", "y+", "h-", "c+", "b-", "c+", "d+"], center: 2),
            line(["x-", "h-", "c-"], center: 1),
            line(["h-", "b+", "b-", "d-", "d+"], center: 0),
            line(["h-"], center: 0),
        ]
        let layout = SubwayLayout(routes)
        for (lane, route) in routes.enumerated() {
            XCTAssertEqual(layout.columns.compactMap { $0.ordinals[lane] }, Array(route.steps.indices))
            XCTAssertEqual(layout.columns[layout.center].ordinals[lane], route.center)
            let visits = layout.columns.flatMap(\.stations).filter { $0.lanes.contains(lane) }
            XCTAssertEqual(visits.map(\.step), route.steps)
        }
    }

    @MainActor
    func testSplitCoordinateUsesEndOfSelectedReferenceVisitOnly() async throws {
        let source = """
        H\tVN:Z:1.2\tRS:Z:ref
        S\ta\tAT
        S\th\tCGTT
        S\tx\tC
        S\ty\tG
        L\ta\t+\th\t-\t0M
        L\th\t-\tx\t+\t0M
        L\th\t-\ty\t+\t0M
        W\tref\t0\tchr\t100\t107\t>a<h>x
        W\tother\t0\tchr\t120\t127\t>a<h>y
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gfa")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        let graph = try GFAGraph.read(url)
        let key = PanSelection(pathIndex: 0, stepIndex: 1, segmentID: "h")
        let view = try await PangenomeGraphSnapshot.query(graph, key)
        XCTAssertEqual(view.splitBase(in: graph, reference: 0), 106)
        XCTAssertNil(view.splitBase(in: graph, reference: 1))
        XCTAssertNil(view.splitBase(in: graph, reference: nil))
        let straight = try await PangenomeGraphSnapshot.query(graph, graph.initialSelection)
        XCTAssertNil(straight.splitBase(in: graph, reference: 0))
    }
}
