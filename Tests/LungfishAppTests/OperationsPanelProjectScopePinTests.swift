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

    /// GH37-MIXED-LIST-PIN. The panel lists `OperationCenter.shared.items`
    /// with no project filter (`OperationsPanelViewController.swift:102,207`)
    /// and the app keeps one panel for every window (`AppDelegate.swift:151`),
    /// so the panel opened from either project's window lists both projects' rows.
    func testPanelFromEitherProjectWindowListsBothProjectsRows() {
        let shared = OperationCenter.shared
        let routeA = OperationRouteContext(
            projectURL: URL(fileURLWithPath: "/tmp/gh37-pin/A.lungfish"), windowStateScopeID: UUID())
        let routeB = OperationRouteContext(
            projectURL: URL(fileURLWithPath: "/tmp/gh37-pin/B.lungfish"), windowStateScopeID: UUID())
        let idA = shared.begin(title: "GH37 pin row of project A", detail: "", operationType: .download,
                               cliCommand: nil, routeContext: routeA).rowID
        let idB = shared.begin(title: "GH37 pin row of project B", detail: "", operationType: .download,
                               cliCommand: nil, routeContext: routeB).rowID
        defer {
            shared.clearItem(id: idA)
            shared.clearItem(id: idB)
        }
        let finishedAt = Date()
        shared.complete(id: idA, detail: "done", finishedAt: finishedAt)
        shared.complete(id: idB, detail: "done", finishedAt: finishedAt.addingTimeInterval(1))

        let routes = Dictionary(uniqueKeysWithValues: shared.items.map { ($0.id, $0.routeContext) })
        XCTAssertEqual(routes[idA]??.projectURL, routeA.projectURL)
        XCTAssertEqual(routes[idB]??.projectURL, routeB.projectURL)

        for window in ["the window of project A", "the window of project B"] {
            let panel = OperationsPanelViewController()
            _ = panel.view
            XCTAssertEqual(
                panel.numberOfRows(in: NSTableView()), shared.items.count,
                "The panel opened from \(window) lists every row of every project")
        }
    }

    /// GH37-TRIM-PIN. `trimCompletedItemsIfNeeded` keeps 20 rows, running
    /// first (`OperationCenter.swift:1100-1111`). Twenty-one finished items
    /// drop the oldest with no row, log line or words. The only trace is the
    /// panel's `.removed(ids:)` change, which deletes its row.
    func testTwentyFirstFinishedItemDropsTheOldestWithNoTrace() {
        let center = OperationCenter()
        let box = ChangeBox()
        let token = center.changes.sink { box.changes.append($0) }
        defer { token.cancel() }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var ids: [UUID] = []
        for index in 0..<20 {
            let id = center.begin(title: "GH37 trim \(index)", detail: "", operationType: .download,
                                  startedAt: start, cliCommand: nil).rowID
            center.complete(id: id, detail: "done", finishedAt: start.addingTimeInterval(Double(index + 1)))
            ids.append(id)
        }
        XCTAssertEqual(center.items.count, 20)
        let logCounts = Dictionary(uniqueKeysWithValues: center.items.map { ($0.id, $0.logEntryCount) })
        box.changes.removeAll()

        let newest = center.begin(title: "GH37 trim 20", detail: "", operationType: .download,
                                  startedAt: start, cliCommand: nil).rowID
        center.complete(id: newest, detail: "done", finishedAt: start.addingTimeInterval(21))

        XCTAssertEqual(center.items.count, 20)
        XCTAssertEqual(Set(center.items.map(\.id)), Set(ids.dropFirst() + [newest]),
                       "The oldest finished row is gone and no row replaces it")
        for item in center.items where item.id != newest {
            XCTAssertEqual(item.logEntryCount, logCounts[item.id], "No kept row gains a log line")
        }
        XCTAssertEqual(box.changes.filter {
            if case .removed = $0 { return true } else { return false }
        }, [.removed(ids: [ids[0]])], "The only trace is one removal change")
    }
}
