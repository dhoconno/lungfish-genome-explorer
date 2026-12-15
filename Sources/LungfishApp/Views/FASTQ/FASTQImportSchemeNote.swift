// FASTQImportSchemeNote.swift - The "Why isn't my scheme listed?" line under the Import FASTQ sheet's primer scheme popup
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

/// The "Why isn't my scheme listed?" line under the primer scheme popup of "Downsample per amplicon after import" (L7), with
/// the words of the Viral Recon wizard's line (``ViralReconWizardSchemeList``). Beside the link, "1 project scheme is left
/// out." appears when a project scheme is. Clicking the link shows each scheme left out with its reason, or says that every
/// scheme of the project is listed, and clicking again hides them. VoiceOver reads whether the list is open.
@MainActor
final class FASTQImportSchemeNote: NSStackView {
    static let linkIdentifier = "fastq-import-amplicon-why-scheme-not-listed"

    private let countLabel = NSTextField(labelWithString: "")
    let linkButton = NSButton(title: ViralReconWizardSchemeList.whyNotListedTitle, target: nil, action: nil)
    private let reasonsLabel = NSTextField(wrappingLabelWithString: ViralReconWizardSchemeList.noneHidden)
    private(set) var isExpanded = false

    /// Called after the link opens or closes the list, so the sheet can take its height from the rows that show.
    var onToggle: (() -> Void)?

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 2
        translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        countLabel.isHidden = true

        linkButton.isBordered = false
        linkButton.attributedTitle = NSAttributedString(string: ViralReconWizardSchemeList.whyNotListedTitle, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        linkButton.target = self
        linkButton.action = #selector(toggle(_:))
        linkButton.setAccessibilityIdentifier(Self.linkIdentifier)
        linkButton.setAccessibilityValue("Collapsed")

        reasonsLabel.font = .systemFont(ofSize: 11)
        reasonsLabel.textColor = .secondaryLabelColor
        reasonsLabel.maximumNumberOfLines = 0
        reasonsLabel.preferredMaxLayoutWidth = 380 // The sheet is 560 wide with 20 margins, under a label column of 130 + 8.
        reasonsLabel.isHidden = true

        let line = NSStackView(views: [countLabel, linkButton])
        line.orientation = .horizontal
        line.spacing = 6
        addArrangedSubview(line)
        addArrangedSubview(reasonsLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The link's words.
    var linkTitle: String { linkButton.attributedTitle.string }
    /// The count line beside the link, nil while no scheme is left out.
    var leftOutWords: String? { countLabel.isHidden ? nil : countLabel.stringValue }
    /// The text the link opens, each scheme left out with its reason on the line under its name.
    var reasonsText: String { reasonsLabel.stringValue }

    func update(_ listing: PrimerSchemePickerListing) {
        let words = listing.leftOutWords
        countLabel.stringValue = words ?? ""
        countLabel.isHidden = words == nil
        reasonsLabel.stringValue = listing.leftOut.isEmpty
            ? ViralReconWizardSchemeList.noneHidden
            : listing.leftOut.map { "\($0.name)\n\($0.reason)" }.joined(separator: "\n")
    }

    @objc private func toggle(_ sender: NSButton) {
        isExpanded.toggle()
        reasonsLabel.isHidden = !isExpanded
        linkButton.setAccessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        NSAccessibility.post(element: linkButton, notification: .valueChanged)
        onToggle?()
    }
}
