// OperationCenterTrimPerProjectTests.swift - GH37-TRIM-PER-PROJECT: project rows are never trimmed (issue 37, H10)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishKit

/// The trim keeps every running row and every finished row of a project, since a project's rows are saved and stay
/// until a person clears them (issue 37, plan H10). Only the rows of no project, which are never saved, keep the cap
/// of 20. Running rows come first, then finished rows newest first. The pin of rows of no project is
/// `OperationsPanelProjectScopePinTests.testTwentyOneFinishedProjectRowsStayAndRowsOfNoProjectKeepTwenty`.
@MainActor
final class OperationCenterTrimPerProjectTests: XCTestCase {
    private let routeA = OperationRouteContext(
        projectURL: URL(fileURLWithPath: "/tmp/gh37-trim/A.lungfish"), windowStateScopeID: nil)
    private let routeB = OperationRouteContext(
        projectURL: URL(fileURLWithPath: "/tmp/gh37-trim/B.lungfish"), windowStateScopeID: nil)
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func begin(_ center: OperationCenter, _ title: String, _ route: OperationRouteContext) -> UUID {
        center.begin(title: title, detail: "", operationType: .download, startedAt: start, cliCommand: nil,
                     routeContext: route).rowID
    }

    func testTwentyRunningRowsAndTwentyOneFinishedRowsOfAProjectAreAllKept() {
        let center = OperationCenter()
        let running = (0..<20).map { begin(center, "GH37 trim running \($0)", routeA) }
        var finished: [UUID] = []
        for index in 0..<21 {
            let id = begin(center, "GH37 trim finished \(index)", routeA)
            center.complete(id: id, detail: "done", finishedAt: start.addingTimeInterval(Double(index + 1)))
            finished.append(id)
        }

        XCTAssertEqual(Set(center.items.map(\.id)), Set(running + finished),
                       "20 running rows and 21 finished rows of A are all kept")
        XCTAssertEqual(Array(center.items.map(\.id).suffix(21)), Array(finished.reversed()),
                       "Running rows come first, then finished rows newest first")
    }

    func testTwentyOneFinishedRowsOfAKeepEveryRowAndBsOlderRow() {
        let center = OperationCenter()
        let idB = begin(center, "GH37 trim finished row of B", routeB)
        center.complete(id: idB, detail: "done", finishedAt: start)
        var idsA: [UUID] = []
        for index in 0..<21 {
            let id = begin(center, "GH37 trim finished row \(index) of A", routeA)
            center.complete(id: id, detail: "done", finishedAt: start.addingTimeInterval(Double(index + 1)))
            idsA.append(id)
        }

        XCTAssertEqual(center.items.map(\.id), Array(idsA.reversed()) + [idB],
                       "A keeps all 21 finished rows, B keeps its older row, and finished rows stay newest first")
    }
}
