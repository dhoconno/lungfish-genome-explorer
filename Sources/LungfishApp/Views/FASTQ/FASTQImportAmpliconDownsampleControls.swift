// FASTQImportAmpliconDownsampleControls.swift - The Import FASTQ sheet's "Downsample per amplicon after import" rows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit
import LungfishWorkflow

/// "Downsample per amplicon after import" and Reads per Amplicon (plan GUI, Import), under the sheet's last row. The box
/// starts off. While it is on, Reads per Amplicon must hold a positive whole number, or a line under it says so and the
/// sheet's Import button stays off. Both controls are standard AppKit controls with labels, so Tab reaches them with Full
/// Keyboard Access and VoiceOver reads their names.
@MainActor
final class FASTQImportAmpliconDownsampleControls: NSStackView, NSTextFieldDelegate {
    static let invalidReadsMessage = "Enter a positive number of reads per amplicon."

    let checkbox = NSButton(checkboxWithTitle: "Downsample per amplicon after import", target: nil, action: nil)
    let readsLabel = NSTextField(labelWithString: "Reads per Amplicon:")
    let readsField = NSTextField(string: "\(AmpliconDownsamplingDefaults.cap)")
    let statusLabel = NSTextField(labelWithString: "")

    /// Called with whether the rows hold a value the import can take, so the sheet can turn Import on or off.
    var onValidityChange: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        translatesAutoresizingMaskIntoConstraints = false

        checkbox.target = self
        checkbox.action = #selector(checkboxToggled(_:))
        checkbox.state = .off
        checkbox.setAccessibilityIdentifier("fastq-import-amplicon-downsample")
        checkbox.applyLungfishHelp(LungfishHelpContent.fastqImportAmpliconDownsample)

        readsLabel.font = .systemFont(ofSize: 12, weight: .medium)
        readsField.font = .systemFont(ofSize: 12)
        readsField.delegate = self
        readsField.setAccessibilityLabel("Reads per Amplicon")
        readsField.setAccessibilityIdentifier("fastq-import-amplicon-reads-per-amplicon")
        readsField.applyLungfishHelp(LungfishHelpContent.fastqAmpliconReadsPerAmplicon)
        readsField.widthAnchor.constraint(equalToConstant: 90).isActive = true

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .lungfishDanger
        // The Oxford Nanopore line runs to three short lines in the 560-point sheet.
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 0
        statusLabel.preferredMaxLayoutWidth = 500

        let row = NSStackView(views: [readsLabel, readsField])
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        addArrangedSubview(checkbox)
        addArrangedSubview(row)
        addArrangedSubview(statusLabel)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Adds the rows to `view` under `anchorView`, and keeps `button` (the sheet's Import) below them.
    func install(in view: NSView, below anchorView: NSView, leading: CGFloat, above button: NSView) {
        view.addSubview(self)
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: anchorView.bottomAnchor, constant: 12),
            leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: leading),
            button.topAnchor.constraint(greaterThanOrEqualTo: bottomAnchor, constant: 16),
        ])
    }

    /// The cap the import passes on, or nil while the box is off or the field holds no positive whole number.
    var readsPerAmplicon: Int? {
        checkbox.state == .on ? Self.readsPerAmplicon(from: readsField.stringValue) : nil
    }

    /// Whether the import can take the rows as they stand: the box off, or on with a positive whole number.
    var isValid: Bool { checkbox.state == .off || readsPerAmplicon != nil }

    nonisolated static func readsPerAmplicon(from text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), value > 0 else { return nil }
        return value
    }

    /// Why the box is off and cannot be turned on, shown under it, or nil while it can be used.
    private(set) var unavailableReason: String?

    /// Hides the rows and turns the box off for an import that never runs the follow-up (the ONT folder import,
    /// review B2).
    func setAvailable(_ available: Bool) {
        isHidden = !available
        guard !available, checkbox.state == .on else { return }
        checkbox.state = .off
        refresh()
    }

    /// Turns the box off with `reason` shown under it, or lets it be used again for nil. Oxford Nanopore reads take
    /// no follow-up, since the sheet has no primer scheme input and ONT reads are never grouped de novo (R-BIO-2).
    func setUnavailableReason(_ reason: String?) {
        unavailableReason = reason
        checkbox.isEnabled = reason == nil
        if reason != nil { checkbox.state = .off }
        refresh()
    }

    @objc private func checkboxToggled(_ sender: NSButton) { refresh() }

    func controlTextDidChange(_ notification: Notification) { refresh() }

    private func refresh() {
        let on = checkbox.state == .on
        readsField.isEnabled = on
        readsLabel.textColor = on ? .labelColor : .disabledControlTextColor
        if let unavailableReason {
            statusLabel.stringValue = unavailableReason
            statusLabel.textColor = .secondaryLabelColor
            statusLabel.isHidden = false
        } else {
            statusLabel.stringValue = isValid ? "" : Self.invalidReadsMessage
            statusLabel.textColor = .lungfishDanger
            statusLabel.isHidden = isValid
        }
        onValidityChange?(isValid)
    }
}
