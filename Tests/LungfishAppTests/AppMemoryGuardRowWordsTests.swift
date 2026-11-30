// AppMemoryGuardRowWordsTests.swift - A row the memory guard cancelled settles in LGE's words, not a person's
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishApp
import LungfishKit

/// MEM-STOP-WORDS (c). The guard's live cancel takes the route a person's Stop takes, so the row settles Cancelled,
/// but with the detail `Stopped by LGE: memory ran low` in place of `Cancelled by user`. The live actions act on the
/// shared `OperationCenter`, so each test begins rows of its own there, settles them and clears them.
@MainActor
final class AppMemoryGuardRowWordsTests: XCTestCase {
    private func beginRow(_ title: String) -> UUID {
        OperationCenter.shared.begin(
            title: title, detail: "Running", operationType: .download, cliCommand: nil, onCancel: {}
        ).rowID
    }

    private func detail(of row: UUID) -> String? {
        OperationCenter.shared.items.first { $0.id == row }?.detail
    }

    /// The guard cancels the row, the worker acknowledges the cancel as every worker does, and the row reads why.
    func testARowTheGuardCancelledSettlesStoppedByLGE() {
        let center = OperationCenter.shared
        let row = beginRow("MEMTEST guard stop")
        defer { center.clearItem(id: row) }
        AppMemoryGuard.Actions.live.cancelOperation(row, "LGE stopped MEMTEST guard stop because it ran low.")
        XCTAssertTrue(center.acknowledgeCancellation(id: row))
        XCTAssertEqual(center.items.first { $0.id == row }?.state, .cancelled)
        XCTAssertEqual(detail(of: row), "Stopped by LGE: memory ran low")
    }

    /// A person's Stop of another row after a guard stop still reads `Cancelled by user`.
    func testAPersonsStopAfterAGuardStopStillSaysCancelledByUser() {
        let center = OperationCenter.shared
        let stopped = beginRow("MEMTEST guard stop first")
        let person = beginRow("MEMTEST person stop")
        defer {
            center.clearItem(id: stopped)
            center.clearItem(id: person)
        }
        AppMemoryGuard.Actions.live.cancelOperation(stopped, "LGE stopped MEMTEST guard stop first because it ran low.")
        center.cancel(id: person)
        XCTAssertTrue(center.acknowledgeCancellation(id: person))
        XCTAssertTrue(center.acknowledgeCancellation(id: stopped))
        XCTAssertEqual(detail(of: person), "Cancelled by user")
    }
}
