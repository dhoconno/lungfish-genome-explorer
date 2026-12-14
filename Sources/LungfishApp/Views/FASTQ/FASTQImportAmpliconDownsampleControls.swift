// FASTQImportAmpliconDownsampleControls.swift - The Import FASTQ sheet's "Downsample per amplicon after import" rows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishIO
import LungfishKit
import LungfishWorkflow

/// "Downsample per amplicon after import", Reads per Amplicon and the primer scheme (plan GUI, Import), under the sheet's
/// last row. The box starts off. While it is on, Reads per Amplicon must hold a positive whole number and a primer scheme
/// must be chosen, with its reference when the scheme's bundle holds none, or a line under the rows says what is missing
/// and the sheet's Import button stays off. The scheme popup lists the built-in schemes, then the project's, then
/// Choose BED File. Every control is a standard AppKit control with a label, so Tab reaches it with Full Keyboard Access
/// and VoiceOver reads its name.
@MainActor
final class FASTQImportAmpliconDownsampleControls: NSStackView, NSTextFieldDelegate {
    static let invalidReadsMessage = "Enter a positive number of reads per amplicon."
    /// The popup's first item, which chooses nothing.
    static let noSchemeTitle = "Choose a primer scheme"
    /// The popup's last item, the escape hatch for a BED the app does not list.
    static let chooseBEDTitle = "Choose BED File…"

    let checkbox = NSButton(checkboxWithTitle: "Downsample per amplicon after import", target: nil, action: nil)
    let readsLabel = NSTextField(labelWithString: "Reads per Amplicon:")
    let readsField = NSTextField(string: "\(AmpliconDownsamplingDefaults.cap)")
    let schemeLabel = NSTextField(labelWithString: "Primer Scheme:")
    let schemePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let referenceButton = NSButton(title: "Choose Reference…", target: nil, action: nil)
    let referenceLabel = NSTextField(labelWithString: "")
    let statusLabel = NSTextField(labelWithString: "")

    /// Called with whether the rows hold a value the import can take, so the sheet can turn Import on or off.
    var onValidityChange: ((Bool) -> Void)?

    private let builtIn: [PrimerSchemeBundle]
    private let project: [PrimerSchemeBundle]
    private var bedFile: URL?
    private var reference: URL?

    /// `builtIn` and `project` are the schemes the popup lists, the built-in ones from the resolver the CLI uses.
    init(builtIn: [PrimerSchemeBundle] = AmpliconPrimerSchemeResolver.builtInSchemes(), project: [PrimerSchemeBundle] = []) {
        self.builtIn = builtIn
        self.project = project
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

        for label in [readsLabel, schemeLabel] { label.font = .systemFont(ofSize: 12, weight: .medium) }
        readsField.font = .systemFont(ofSize: 12)
        readsField.delegate = self
        readsField.setAccessibilityLabel("Reads per Amplicon")
        readsField.setAccessibilityIdentifier("fastq-import-amplicon-reads-per-amplicon")
        readsField.applyLungfishHelp(LungfishHelpContent.fastqAmpliconReadsPerAmplicon)
        readsField.widthAnchor.constraint(equalToConstant: 90).isActive = true

        fillSchemePopup()
        // About a hundred schemes with long titles (F10): the popup keeps the sheet's width and cuts a long title short.
        schemePopup.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true
        schemePopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        (schemePopup.cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingTail
        schemePopup.target = self
        schemePopup.action = #selector(schemeChosen(_:))
        schemePopup.setAccessibilityLabel("Primer Scheme")
        schemePopup.setAccessibilityIdentifier("fastq-import-amplicon-primer-scheme")
        schemePopup.applyLungfishHelp(LungfishHelpContent.fastqAmpliconPrimerScheme)
        referenceButton.target = self
        referenceButton.action = #selector(referenceClicked(_:))
        referenceButton.setAccessibilityIdentifier("fastq-import-amplicon-reference")
        referenceLabel.font = .systemFont(ofSize: 11)
        referenceLabel.textColor = .secondaryLabelColor
        referenceLabel.lineBreakMode = .byTruncatingMiddle

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .lungfishDanger
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 0
        statusLabel.preferredMaxLayoutWidth = 500

        let readsRow = row([readsLabel, readsField])
        let schemeRow = row([schemeLabel, schemePopup])
        let referenceRow = row([referenceButton, referenceLabel])
        addArrangedSubview(checkbox)
        addArrangedSubview(readsRow)
        addArrangedSubview(schemeRow)
        addArrangedSubview(referenceRow)
        addArrangedSubview(statusLabel)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func row(_ views: [NSView]) -> NSStackView {
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.spacing = 8
        row.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        return row
    }

    /// The placeholder, the built-in schemes under a heading per organism, the project's schemes under In This Project,
    /// then Choose BED File (F10). Within a heading schemes go by upstream status, and each title shows the amplicon
    /// size and status (``PrimerSchemePresentation``). Each scheme item holds its bundle's folder as its represented
    /// object.
    private func fillSchemePopup() {
        schemePopup.removeAllItems()
        schemePopup.addItem(withTitle: Self.noSchemeTitle)
        var groups = PrimerSchemePresentation.organismGroups(builtIn).map { ($0.organism, $0.schemes) }
        if !project.isEmpty { groups.append((PrimerSchemePickerView.projectHeading, PrimerSchemePresentation.ordered(project))) }
        for (heading, schemes) in groups {
            schemePopup.menu?.addItem(.separator())
            schemePopup.menu?.addItem(NSMenuItem.sectionHeader(title: heading))
            for scheme in schemes {
                let item = NSMenuItem(title: PrimerSchemePresentation.title(of: scheme), action: nil, keyEquivalent: "")
                item.representedObject = scheme.url
                schemePopup.menu?.addItem(item)
            }
        }
        schemePopup.menu?.addItem(.separator())
        schemePopup.addItem(withTitle: Self.chooseBEDTitle)
        schemePopup.lastItem?.tag = Self.bedItemTag
    }

    /// The tag of the Choose BED File item, whose title names the chosen file once there is one.
    private static let bedItemTag = 1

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

    /// The scheme the popup shows, nil for the placeholder or a chosen BED file.
    var selectedScheme: PrimerSchemeBundle? {
        guard let folder = schemePopup.selectedItem?.representedObject as? URL else { return nil }
        return (builtIn + project).first { $0.url == folder }
    }

    /// The primer input the follow-up passes, nil while the box is off.
    var primerInput: AmpliconDownsamplePrimerInput? {
        guard checkbox.state == .on else { return nil }
        if let bedFile { return AmpliconDownsamplePrimerInput(bedPath: bedFile.path, referencePath: reference?.path) }
        guard let scheme = selectedScheme else { return AmpliconDownsamplePrimerInput(referencePath: reference?.path) }
        return .scheme(scheme, builtIn: builtIn, referencePath: reference?.path)
    }

    /// Whether the import can take the rows as they stand: the box off, or on with a positive whole number and a
    /// complete primer input.
    var isValid: Bool { checkbox.state == .off || (readsPerAmplicon != nil && primerInput?.problem == nil) }

    nonisolated static func readsPerAmplicon(from text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), value > 0 else { return nil }
        return value
    }

    /// Hides the rows and turns the box off for an import that never runs the follow-up (the ONT folder import,
    /// review B2).
    func setAvailable(_ available: Bool) {
        isHidden = !available
        guard !available, checkbox.state == .on else { return }
        checkbox.state = .off
        refresh()
    }

    /// Picks the scheme of a bundle folder in the popup, as a click on its item does.
    func selectScheme(at folder: URL) {
        guard let index = schemePopup.itemArray.firstIndex(where: { ($0.representedObject as? URL) == folder }) else { return }
        schemePopup.selectItem(at: index)
        bedFile = nil
        refresh()
    }

    /// A BED file chosen with Choose BED File, in place of a scheme.
    func chooseBEDFile(_ file: URL) {
        bedFile = file
        refresh()
    }

    /// The reference chosen with Choose Reference.
    func chooseReference(_ file: URL) {
        reference = file
        refresh()
    }

    @objc private func checkboxToggled(_ sender: NSButton) { refresh() }

    func controlTextDidChange(_ notification: Notification) { refresh() }

    @objc private func schemeChosen(_ sender: NSPopUpButton) {
        guard sender.selectedTag() == Self.bedItemTag else {
            bedFile = nil
            refresh()
            return
        }
        // The panel opens without blocking (`begin`), as AppKitConcurrencyModalSafetyTests requires.
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a primer BED file."
        panel.begin { [weak self] response in
            guard let self else { return }
            if response == .OK, let url = panel.url {
                self.chooseBEDFile(url)
                return
            }
            // A cancel keeps an earlier BED file, or goes back to the placeholder.
            if self.bedFile == nil { self.schemePopup.selectItem(at: 0) }
            self.refresh()
        }
    }

    @objc private func referenceClicked(_ sender: NSButton) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the reference sequence of this primer scheme."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.chooseReference(url)
        }
    }

    private func refresh() {
        let on = checkbox.state == .on
        for control in [readsField, schemePopup, referenceButton] as [NSControl] { control.isEnabled = on }
        for label in [readsLabel, schemeLabel] { label.textColor = on ? .labelColor : .disabledControlTextColor }
        let bedItem = schemePopup.menu?.item(withTag: Self.bedItemTag)
        bedItem?.title = bedFile.map { "BED: \($0.lastPathComponent)" } ?? Self.chooseBEDTitle
        if bedFile != nil { schemePopup.selectItem(withTag: Self.bedItemTag) }
        let primer = primerInput
        let referenceRow = referenceButton.superview
        if let primer, primer.needsReference {
            referenceRow?.isHidden = false
            referenceButton.isHidden = false
            referenceLabel.stringValue = reference?.lastPathComponent ?? "No reference sequence"
        } else if let primer, primer.scheme != nil {
            referenceRow?.isHidden = false
            referenceButton.isHidden = true
            referenceLabel.stringValue = AmpliconDownsampleSchemeWords.referenceFromScheme
        } else {
            referenceRow?.isHidden = true
        }
        let message: String? = !on ? nil : (readsPerAmplicon == nil ? Self.invalidReadsMessage : primer?.problem)
        statusLabel.stringValue = message ?? ""
        statusLabel.isHidden = message == nil
        onValidityChange?(isValid)
    }
}
