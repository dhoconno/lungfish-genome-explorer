// OperationsPanelViewController+CancelAllPending.swift - The footer's Cancel All Pending button (F-OPSCANCEL)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Combine
import LungfishKit

extension OperationsPanelScope {
    /// Whether Cancel All Pending in this panel cancels `item`. That is a row the panel lists whose own Cancel would stop
    /// it now: a running row with a Cancel, or a waiting row with one, such as a BLAST search parked at NCBI. A row that is
    /// already cancelling, has ended or was interrupted is left, and so is a running or waiting row with no Cancel.
    func cancelsOnCancelAllPending(_ item: OperationCenter.Item) -> Bool {
        item.isCancellable && shows(item)
    }

    /// The ids of the rows Cancel All Pending in this panel cancels, in the center's order.
    @MainActor
    func pendingCancelIDs(in center: OperationCenter = .shared) -> [UUID] {
        center.items.filter(cancelsOnCancelAllPending).map(\.id)
    }

    /// Cancels each row ``pendingCancelIDs(in:)`` names through ``OperationCenter/cancel(id:)``, which is what the row's
    /// own Cancel runs. It never takes the quit path, ``OperationCenter/cancelAll()``, so a BLAST search it cancels is
    /// stopped at NCBI as a person's Stop is, and another project's row is never touched.
    /// - Returns: How many rows it cancelled.
    @MainActor
    @discardableResult
    func cancelAllPending(in center: OperationCenter = .shared) -> Int {
        let ids = pendingCancelIDs(in: center)
        for id in ids { center.cancel(id: id) }
        return ids.count
    }
}

extension OperationsPanelViewController {
    static let cancelAllPendingButtonIdentifier = "operations-cancel-all-pending-button"

    /// Adds Cancel All Pending to the footer, left of `clearButton`, and keeps it on only while the panel lists a row it
    /// would cancel. Every change the center sends can start or end such a row, so each one refreshes the button.
    /// - Returns: The button, for the footer's next control to sit beside.
    func installCancelAllPendingButton(beside clearButton: NSButton) -> NSButton {
        let button = NSButton(title: "Cancel All Pending", target: self, action: #selector(cancelAllPendingFromFooter(_:)))
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setAccessibilityIdentifier(Self.cancelAllPendingButtonIdentifier)
        button.toolTip = "Cancel each running or waiting operation this panel lists"
        footerView.addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -8),
            button.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
        ])
        OperationCenter.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.refreshCancelAllPendingButton() } }
            .store(in: &cancellables)
        refreshCancelAllPendingButton()
        return button
    }

    /// Turns Cancel All Pending on while the panel lists a row it would cancel, and off otherwise.
    func refreshCancelAllPendingButton() {
        guard let button = footerView.subviews.first(where: {
            $0.accessibilityIdentifier() == Self.cancelAllPendingButtonIdentifier
        }) as? NSButton else { return }
        button.isEnabled = OperationCenter.shared.items.contains(where: scope.cancelsOnCancelAllPending)
    }

    /// Asks in a sheet on the panel, then cancels each row the panel lists that a person could cancel. With nothing left
    /// to cancel, such as a row that ended before the button heard of it, it asks nothing.
    @objc func cancelAllPendingFromFooter(_ sender: Any?) {
        let count = scope.pendingCancelIDs().count
        guard count > 0 else {
            refreshCancelAllPendingButton()
            return
        }
        guard let window = view.window else {
            NSSound.beep()
            return
        }
        let scope = self.scope
        Self.cancelAllPendingAlert(count: count).beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            scope.cancelAllPending()
        }
    }

    /// The sheet Cancel All Pending shows, built and not shown. One sentence names the count. "Cancel Operations" is
    /// destructive and lets go of Return, which "Keep Running" takes, so a stray Return cancels nothing.
    static func cancelAllPendingAlert(count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = count == 1
            ? "Cancel 1 operation that has not finished?"
            : "Cancel \(count) operations that have not finished?"
        let cancelButton = alert.addButton(withTitle: "Cancel Operations")
        cancelButton.hasDestructiveAction = true
        cancelButton.keyEquivalent = ""
        alert.addButton(withTitle: "Keep Running").keyEquivalent = "\r"
        alert.applyLungfishBranding()
        return alert
    }
}
