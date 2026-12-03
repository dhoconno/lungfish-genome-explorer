// OperationCenterTrimPerProjectTests.swift - GH37-TRIM-PER-PROJECT: the 20-row cap counts finished rows, per project
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishKit

/// The trim keeps every running row and each project's 20 newest finished rows (rows of no project form one group),
/// running rows first and then finished rows newest first. The one-group pin is
/// `OperationsPanelProjectScopePinTests.testTwentyFirstFinishedItemDropsTheOldestWithNoTrace`.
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

    func testTwentyRunningRowsKeepTheFinishedRowOfTheSameProject() {
        let center = OperationCenter()
        let running = (0..<20).map { begin(center, "GH37 trim running \($0)", routeA) }
        let finished = begin(center, "GH37 trim finished", routeA)
        center.complete(id: finished, detail: "done", finishedAt: start.addingTimeInterval(1))

        XCTAssertTrue(center.items.contains { $0.id == finished }, "20 running rows in A keep A's finished row")
        XCTAssertEqual(Set(center.items.map(\.id)), Set(running + [finished]))
        XCTAssertEqual(center.items.last?.id, finished, "Running rows come first")
    }

    func testTwentyOneFinishedRowsOfAKeepBsOlderFinishedRow() {
        let center = OperationCenter()
        let idB = begin(center, "GH37 trim finished row of B", routeB)
        center.complete(id: idB, detail: "done", finishedAt: start)
        var idsA: [UUID] = []
        for index in 0..<21 {
            let id = begin(center, "GH37 trim finished row \(index) of A", routeA)
            center.complete(id: id, detail: "done", finishedAt: start.addingTimeInterval(Double(index + 1)))
            idsA.append(id)
        }

        XCTAssertTrue(center.items.contains { $0.id == idB }, "21 finished rows in A keep B's one older finished row")
        XCTAssertEqual(center.items.map(\.id), Array(idsA.dropFirst().reversed()) + [idB],
                       "A keeps its 20 newest finished rows, and finished rows stay newest first")
    }
}
