// OperationsPanelProjectScopePinTests.swift - GH37 pins of the Operations panel's list scope and trim
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Combine
import XCTest
@testable import LungfishApp
@testable import LungfishKit

/// Issue 37 (GH37) pins of today's behaviour, not of the wanted one. The
/// build lanes from the GH37 design page flip these assertions when the panel
/// becomes per project and its history is kept.
@MainActor
final class OperationsPanelProjectScopePinTests: XCTestCase {

    private final class ChangeBox {
        var changes: [OperationCenter.Change] = []
    }

    /// GH37-PANEL-SCOPE, flipped from GH37-MIXED-LIST-PIN. Each project
    /// window's panel lists its project's rows and the rows of no project
    /// (an install), never another project's. The panel with no project lists
    /// every row, as the one shared panel did.
    func testEachProjectWindowsPanelListsItsOwnRowsAndAppWideRowsOnly() throws {
        let shared = OperationCenter.shared
        let routeA = OperationRouteContext(
            projectURL: URL(fileURLWithPath: "/tmp/gh37-pin/A.lungfish"), windowStateScopeID: UUID())
        let routeB = OperationRouteContext(
            projectURL: URL(fileURLWithPath: "/tmp/gh37-pin/B.lungfish"), windowStateScopeID: UUID())
        let idA = shared.begin(title: "GH37 pin row of project A", detail: "", operationType: .download,
                               cliCommand: nil, routeContext: routeA).rowID
        let idB = shared.begin(title: "GH37 pin row of project B", detail: "", operationType: .download,
                               cliCommand: nil, routeContext: routeB).rowID
        let idInstall = shared.begin(title: "GH37 pin install row of no project", detail: "",
                                     operationType: .download, cliCommand: nil).rowID
        defer {
            shared.clearItem(id: idA)
            shared.clearItem(id: idB)
            shared.clearItem(id: idInstall)
        }
        let finishedAt = Date()
        shared.complete(id: idA, detail: "done", finishedAt: finishedAt)
        shared.complete(id: idB, detail: "done", finishedAt: finishedAt.addingTimeInterval(1))
        shared.complete(id: idInstall, detail: "done", finishedAt: finishedAt.addingTimeInterval(2))

        let routes = Dictionary(uniqueKeysWithValues: shared.items.map { ($0.id, $0.routeContext) })
        XCTAssertEqual(routes[idA]??.projectURL, routeA.projectURL)
        XCTAssertEqual(routes[idB]??.projectURL, routeB.projectURL)

        let panelA = Set(try gh37PanelRowIDs(OperationsPanelScope(projectURL: routeA.projectURL)))
        XCTAssertTrue(panelA.isSuperset(of: [idA, idInstall]), "A's panel lists A's row and the install row")
        XCTAssertFalse(panelA.contains(idB), "A's panel never lists B's row")

        let panelB = Set(try gh37PanelRowIDs(OperationsPanelScope(projectURL: routeB.projectURL)))
        XCTAssertTrue(panelB.isSuperset(of: [idB, idInstall]), "B's panel lists B's row and the install row")
        XCTAssertFalse(panelB.contains(idA), "B's panel never lists A's row")

        let panelOfNoProject = try gh37PanelRowIDs(.allProjects)
        XCTAssertTrue(Set(panelOfNoProject).isSuperset(of: [idA, idB, idInstall]),
                      "The panel with no project lists all three rows")
        XCTAssertEqual(panelOfNoProject.count, shared.items.count, "The panel with no project lists every row")
    }

    /// GH37-TRIM-PIN, flipped by issue 37's saved history (plan H10). A
    /// project's rows are saved and stay until a person clears them, so 21
    /// finished rows of one project are all kept. Rows of no project are never
    /// saved and keep the cap of 20 (`OperationCenter+TrimPolicy.swift`).
    /// Starting a 21st such row drops nothing, and finishing it drops the
    /// oldest one with no row, log line or words. The only trace is the
    /// panel's `.removed(ids:)` change at that completion.
    func testTwentyOneFinishedProjectRowsStayAndRowsOfNoProjectKeepTwenty() {
        let center = OperationCenter()
        let box = ChangeBox()
        let token = center.changes.sink { box.changes.append($0) }
        defer { token.cancel() }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let route = OperationRouteContext(
            projectURL: URL(fileURLWithPath: "/tmp/gh37-pin/A.lungfish"), windowStateScopeID: nil)
        func finish(_ index: Int, route: OperationRouteContext?) -> UUID {
            let id = center.begin(title: "GH37 trim \(index)", detail: "", operationType: .download,
                                  startedAt: start, cliCommand: nil, routeContext: route).rowID
            center.complete(id: id, detail: "done", finishedAt: start.addingTimeInterval(Double(index + 1)))
            return id
        }
        let projectIDs = (0..<21).map { finish($0, route: route) }
        XCTAssertEqual(Set(center.items.map(\.id)), Set(projectIDs), "21 finished rows of a project are all kept")
        XCTAssertFalse(box.changes.contains {
            if case .removed = $0 { return true } else { return false }
        }, "No project row is trimmed")

        let ids = (0..<20).map { finish(100 + $0, route: nil) }
        XCTAssertEqual(center.items.count, 41)
        let logCounts = Dictionary(uniqueKeysWithValues: center.items.map { ($0.id, $0.logEntryCount) })
        box.changes.removeAll()

        let newest = center.begin(title: "GH37 trim 120", detail: "", operationType: .download,
                                  startedAt: start, cliCommand: nil).rowID
        XCTAssertEqual(center.items.count, 42, "A running row pushes no finished row out")
        XCTAssertTrue(box.changes.allSatisfy {
            if case .removed = $0 { return false } else { return true }
        }, "Starting the 21st row of no project removes nothing")
        center.complete(id: newest, detail: "done", finishedAt: start.addingTimeInterval(121))

        XCTAssertEqual(center.items.count, 41)
        XCTAssertEqual(Set(center.items.map(\.id)), Set(projectIDs + ids.dropFirst() + [newest]),
                       "The oldest row of no project is gone, no row replaces it, and every project row stays")
        for item in center.items where item.id != newest {
            XCTAssertEqual(item.logEntryCount, logCounts[item.id], "No kept row gains a log line")
        }
        XCTAssertEqual(box.changes.filter {
            if case .removed = $0 { return true } else { return false }
        }, [.removed(ids: [ids[0]])], "The only trace is one removal change")
    }
}
