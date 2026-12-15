// OperationsMenuCancelAllSheetTests.swift - The words and keys of Operations > Cancel All Operations (F-OPSCANCEL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishKit

/// The menu's sheet counts only the rows `OperationCenter.cancelAll()` cancels, and gives Return to Keep Running as the
/// Operations panel's Cancel All Pending sheet does. What the menu cancels is not changed.
@MainActor
final class OperationsMenuCancelAllSheetTests: XCTestCase {
    private var rows: [UUID] = []

    override func tearDown() async throws {
        let center = OperationCenter.shared
        for id in rows {
            switch center.items.first(where: { $0.id == id })?.state {
            case .running?: _ = center.complete(id: id, detail: "test cleanup")
            case .waiting?:
                center.reopen(id: id, detail: "test cleanup")
                _ = center.complete(id: id, detail: "test cleanup")
            default: break
            }
            center.clearItem(id: id)
        }
        rows = []
        try await super.tearDown()
    }

    private func begin(_ title: String, cancellable: Bool) -> UUID {
        let id = OperationCenter.shared.begin(
            title: title, detail: "", operationType: .download, cliCommand: nil,
            routeContext: nil, onCancel: cancellable ? { @Sendable in } : nil
        ).rowID
        rows.append(id)
        return id
    }

    /// Only a running row with a Cancel is counted. A waiting row with a Cancel, which `cancelAll()` leaves, and a running
    /// row with no Cancel are not.
    func testTheMenuSheetCountsOnlyRunningRowsThatItCancels() {
        let center = OperationCenter.shared
        let running = begin("menu running row", cancellable: true)
        let waiting = begin("menu waiting row with a Cancel", cancellable: true)
        XCTAssertTrue(center.park(id: waiting, detail: "Waiting at NCBI"))
        let stuck = begin("menu running row with no Cancel", cancellable: false)
        let mine = center.items.filter { [running, waiting, stuck].contains($0.id) }
        XCTAssertEqual(mine.count, 3)
        XCTAssertEqual(AppDelegate.cancelAllOperationsCount(in: mine), 1)
    }

    /// "Keep Running" is the Return default and "Cancel Operations" is destructive, as in the panel's sheet.
    func testTheMenuSheetKeepsRunningOnReturnAndDrawsCancelAsDestructive() {
        let alert = AppDelegate.cancelAllOperationsAlert(count: 2)
        XCTAssertEqual(alert.messageText, "Cancel All Operations?")
        XCTAssertEqual(alert.informativeText, "This will cancel 2 running operations.")
        XCTAssertEqual(AppDelegate.cancelAllOperationsAlert(count: 1).informativeText, "This will cancel 1 running operation.")
        XCTAssertEqual(alert.buttons.map(\.title), ["Cancel Operations", "Keep Running"])
        XCTAssertTrue(alert.buttons[0].hasDestructiveAction)
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "", "Return does not cancel")
        XCTAssertEqual(alert.buttons[1].keyEquivalent, "\r", "Keep Running is the default")
    }

    // MARK: - Whether the menu item is on

    /// The Operations menu's item, after the menu delegate has updated it, and what the app delegate's validation says.
    private func cancelAllItemState() throws -> (menuIsEnabled: Bool, validates: Bool) {
        _ = NSApplication.shared
        let mainMenu = MainMenu.createMainMenu()
        let operationsMenu = try XCTUnwrap(mainMenu.items.first { $0.title == "Operations" }?.submenu)
        OperationsMenuDelegate.shared.menuNeedsUpdate(operationsMenu)
        let item = try XCTUnwrap(
            operationsMenu.items.first { $0.action == #selector(OperationsMenuActions.cancelAllOperations(_:)) }
        )
        return (item.isEnabled, AppDelegate().validateMenuItem(item))
    }

    /// With only a waiting row, `cancelAll()` leaves it and the sheet counts none, so Cancel All Operations is off in the
    /// menu's own update and in the app delegate's validation. With a running row that has a Cancel, both are on.
    func testTheMenuItemIsOffWithOnlyAWaitingRowAndOnWithARunningOne() throws {
        let center = OperationCenter.shared
        XCTAssertEqual(
            AppDelegate.cancelAllOperationsCount(in: center.items), 0,
            "another test left a running row with a Cancel"
        )
        let waiting = begin("menu waiting row", cancellable: true)
        XCTAssertTrue(center.park(id: waiting, detail: "Waiting at NCBI"))
        var state = try cancelAllItemState()
        XCTAssertFalse(state.menuIsEnabled, "a waiting row is not cancelled by Cancel All Operations")
        XCTAssertFalse(state.validates, "a waiting row is not cancelled by Cancel All Operations")

        _ = begin("menu running row", cancellable: true)
        state = try cancelAllItemState()
        XCTAssertTrue(state.menuIsEnabled)
        XCTAssertTrue(state.validates)
    }
}
