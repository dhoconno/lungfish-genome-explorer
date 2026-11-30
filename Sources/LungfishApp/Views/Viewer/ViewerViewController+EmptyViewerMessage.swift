// ViewerViewController+EmptyViewerMessage.swift - A message the status bar cuts, shown whole in the empty canvas
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

extension ViewerViewController {
    /// Shows a message other than the two defaults, such as a refusal, whole in the empty canvas under its placeholder,
    /// wrapped and selectable. The status bar gives the message a third of its width and cuts its middle, and keeps
    /// that line and its tooltip (STATUS-BAR-CUTS-WORDS).
    func showEmptyViewerMessage(_ message: String) {
        let shows = !message.isEmpty && message != "No sequence loaded" && message != "No sequence selected"
        guard shows || emptyViewerMessageLabel != nil else { return }
        let label = emptyViewerMessageLabel ?? NSTextField(wrappingLabelWithString: "")
        if emptyViewerMessageLabel == nil {
            emptyViewerMessageLabel = label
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
