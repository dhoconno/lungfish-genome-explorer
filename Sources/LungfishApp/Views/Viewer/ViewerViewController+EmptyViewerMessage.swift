// ViewerViewController+EmptyViewerMessage.swift - A message the status bar cuts, shown whole in the empty canvas
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

extension ViewerViewController {
    static let emptyViewerMessageID = NSUserInterfaceItemIdentifier("viewer-empty-message")

    /// The empty canvas's whole, selectable copy of a message the status bar cuts, found in the canvas by its identifier.
    var emptyViewerMessageLabel: NSTextField? {
        viewerView?.subviews.first { $0.identifier == Self.emptyViewerMessageID } as? NSTextField
    }

    /// Every content installation, including the same mode, dismisses saved analysis results and the empty viewer's
    /// message, which `clearViewport` shows again after its own `.empty` (`contentMode`'s `didSet`).
    func dismissSavedResultsAndEmptyViewerMessage() {
        clearSurface(ifShowing: .bundle(.primerAnalysis), .analysis(.primerOrder))
        emptyViewerMessageLabel?.isHidden = true
    }

    /// Writes `message` to the status bar and shows it whole in the empty canvas as well (`clearViewport`).
    func updateStatusBarAndEmptyViewerMessage(_ message: String) {
        statusBar.update(position: message, selection: nil, scale: 1.0)
        showEmptyViewerMessage(message)
    }

    /// Shows a message other than the two defaults, such as a refusal, whole in the empty canvas under its placeholder,
    /// wrapped and selectable. The status bar gives the message a third of its width and cuts its middle, and keeps
    /// that line and its tooltip (STATUS-BAR-CUTS-WORDS).
    func showEmptyViewerMessage(_ message: String) {
        let shows = !message.isEmpty && message != "No sequence loaded" && message != "No sequence selected"
        guard shows || emptyViewerMessageLabel != nil else { return }
        let label = emptyViewerMessageLabel ?? NSTextField(wrappingLabelWithString: "")
        if emptyViewerMessageLabel == nil {
            label.identifier = Self.emptyViewerMessageID
            label.translatesAutoresizingMaskIntoConstraints = false
            label.isSelectable = true
            label.alignment = .center
            label.textColor = .secondaryLabelColor
            label.preferredMaxLayoutWidth = 520
            label.setAccessibilityIdentifier("viewer-empty-message")
            viewerView.addSubview(label)
            NSLayoutConstraint.activate([
                label.centerXAnchor.constraint(equalTo: viewerView.centerXAnchor),
                label.topAnchor.constraint(equalTo: viewerView.centerYAnchor, constant: 40),
                label.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
                label.widthAnchor.constraint(lessThanOrEqualTo: viewerView.widthAnchor, constant: -48),
            ])
        }
        label.stringValue = shows ? message : ""
        label.isHidden = !shows
    }
}
