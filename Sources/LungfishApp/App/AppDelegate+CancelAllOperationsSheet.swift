// AppDelegate+CancelAllOperationsSheet.swift - The count and sheet of Operations > Cancel All Operations (F-OPSCANCEL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit

extension AppDelegate {
    /// How many of `items` Operations > Cancel All Operations cancels: the running rows with a Cancel. A waiting row, such
    /// as a BLAST search parked at NCBI, is left by ``OperationCenter/cancelAll()``, so it is not counted.
    static func cancelAllOperationsCount(in items: [OperationCenter.Item]) -> Int {
        items.filter { $0.state == .running && $0.isCancellable }.count
    }

    /// Whether Operations > Cancel All Operations is on: only while ``cancelAllOperationsCount(in:)`` is above 0. The
    /// menu's own update and `validateMenuItem` both ask this, so the item cannot be on when a click would do nothing.
    static func cancelAllOperationsIsAvailable(in items: [OperationCenter.Item] = OperationCenter.shared.items) -> Bool {
        cancelAllOperationsCount(in: items) > 0
    }

    /// The sheet Cancel All Operations shows, built and not shown. "Cancel Operations" is destructive and lets go of
    /// Return, which "Keep Running" takes, as in the Operations panel's Cancel All Pending sheet.
    static func cancelAllOperationsAlert(count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Cancel All Operations?"
        alert.informativeText = "This will cancel \(count) running operation\(count == 1 ? "" : "s")."
        alert.alertStyle = .warning
        let cancelButton = alert.addButton(withTitle: "Cancel Operations")
        cancelButton.hasDestructiveAction = true
        cancelButton.keyEquivalent = ""
        alert.addButton(withTitle: "Keep Running").keyEquivalent = "\r"
        return alert
    }
}
