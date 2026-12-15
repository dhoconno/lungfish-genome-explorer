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

    /// Cancels each of `ids` that this panel still lists and a person can still cancel, through
    /// ``OperationCenter/cancel(id:)``, which is what the row's own Cancel runs. It never takes the quit path,
    /// ``OperationCenter/cancelAll()``, so a BLAST search it cancels is stopped at NCBI as a person's Stop is, and
    /// another project's row is never touched.
    /// - Returns: How many rows it cancelled.
    @MainActor
    @discardableResult
    func cancelAllPending(_ ids: [UUID], in center: OperationCenter = .shared) -> Int {
        let pending = Set(pendingCancelIDs(in: center))
        let taken = ids.filter { pending.contains($0) }
        for id in taken { center.cancel(id: id) }
        return taken.count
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

    /// Asks in a sheet on the panel, then cancels each row the sheet counted that a person can still cancel. A row that
    /// starts while the sheet is up was not counted and is left. With nothing left to cancel, such as a row that ended
    /// before the button heard of it, it asks nothing.
    @objc func cancelAllPendingFromFooter(_ sender: Any?) {
        let ids = scope.pendingCancelIDs()
        guard !ids.isEmpty else {
            refreshCancelAllPendingButton()
            return
        }
        // The button sits in the panel's own window, so a click always has one.
        guard let window = view.window else { return }
        let scope = self.scope
        Self.cancelAllPendingAlert(count: ids.count).beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            scope.cancelAllPending(ids)
        }
    }

    /// The sheet Cancel All Pending shows, built and not shown. One sentence names the count and a second says what a
    /// BLAST search and a partial result do. "Cancel Operations" is destructive and lets go of Return, which
    /// "Keep Running" takes, so a stray Return cancels nothing.
    static func cancelAllPendingAlert(count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = count == 1
            ? "Cancel 1 operation that has not finished?"
            : "Cancel \(count) operations that have not finished?"
        alert.informativeText = "A BLAST search waiting at NCBI is stopped there and its results will not arrive. "
            + "A cancelled operation that left files behind offers Remove Partial Output on its row."
        let cancelButton = alert.addButton(withTitle: "Cancel Operations")
        cancelButton.hasDestructiveAction = true
        cancelButton.keyEquivalent = ""
        alert.addButton(withTitle: "Keep Running").keyEquivalent = "\r"
        alert.applyLungfishBranding()
        return alert
    }
}
