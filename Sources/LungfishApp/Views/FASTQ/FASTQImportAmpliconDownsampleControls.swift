// FASTQImportAmpliconDownsampleControls.swift - The Import FASTQ sheet's "Downsample per amplicon after import" rows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishIO
import LungfishKit
import LungfishWorkflow

/// "Downsample per amplicon after import", Reads per Amplicon and the primer scheme (plan GUI, Import), the rows the
/// Tiled (overlapping) amplicons protocol shows directly under the Import Protocol popup
/// (``FASTQImportProtocolControls``), in the sheet's stack (``FASTQImportSheetLayout``). The box starts off. While it is on, Reads per Amplicon must hold a positive whole number and a primer scheme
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
    /// The "Why isn't my scheme listed?" line under the scheme popup (L7).
    let schemeNote = FASTQImportSchemeNote()
    /// The load that narrows the popup to the schemes the downsampler can use (L7). A test awaits it.
    private(set) var schemeLoad: Task<Void, Never>?

    /// Called with whether the rows hold a value the import can take, so the sheet can turn Import on or off.
    var onValidityChange: ((Bool) -> Void)?

    private let builtIn: [PrimerSchemeBundle]
    private let project: [PrimerSchemeBundle]
    /// The schemes the popup lists: every one given until the downsampler's answers arrive, then the ones it can use.
    private var listed: (builtIn: [PrimerSchemeBundle], project: [PrimerSchemeBundle])
    private var bedFile: URL?
    private var reference: URL?

    /// `builtIn` and `project` are the schemes the popup lists, the built-in ones from the resolver the CLI uses.
    init(builtIn: [PrimerSchemeBundle] = AmpliconPrimerSchemeResolver.builtInSchemes(), project: [PrimerSchemeBundle] = []) {
        self.builtIn = builtIn
        self.project = project
        listed = (builtIn, project)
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

        // The labels share the sheet's label column, and Choose Reference starts in its control column.
        addArrangedSubview(checkbox)
        addArrangedSubview(FASTQImportSheetLayout.labelledRow(readsLabel, [readsField]))
        addArrangedSubview(FASTQImportSheetLayout.labelledRow(schemeLabel, [schemePopup]))
        addArrangedSubview(FASTQImportSheetLayout.labelledRow(nil, [schemeNote]))
        addArrangedSubview(FASTQImportSheetLayout.labelledRow(nil, [referenceButton, referenceLabel]))
        addArrangedSubview(statusLabel)
        schemeNote.onToggle = { [weak self] in self?.refresh() }
        refresh()
        schemeLoad = Task { [weak self] in await self?.narrowSchemes() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The placeholder, the built-in schemes under a heading per organism, the project's schemes under In This Project,
    /// then Choose BED File (F10). Within a heading schemes go by upstream status, and each title shows the amplicon
    /// size and status (``PrimerSchemePresentation``). Each scheme item holds its bundle's folder as its represented
    /// object.
    private func fillSchemePopup() {
        let chosen = schemePopup.selectedItem?.representedObject as? URL
        schemePopup.removeAllItems()
        schemePopup.addItem(withTitle: Self.noSchemeTitle)
        var groups = PrimerSchemePresentation.organismGroups(listed.builtIn).map { ($0.organism, $0.schemes) }
        if !listed.project.isEmpty {
            groups.append((PrimerSchemePickerView.projectHeading, PrimerSchemePresentation.ordered(listed.project)))
        }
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
        if let chosen, let index = schemePopup.itemArray.firstIndex(where: { ($0.representedObject as? URL) == chosen }) {
            schemePopup.selectItem(at: index)
        }
    }

    /// Narrows the popup to the schemes the downsampler can use and fills the "Why isn't my scheme listed?" line (L7), which
    /// names each scheme left out and why. Until the answers arrive the popup holds every scheme given, and a person cannot
    /// open it in that time. A scheme the person chose stays chosen when it is still listed.
    private func narrowSchemes() async {
        let listing = await PrimerSchemePickerListing.load(consumer: .downsample, builtIn: builtIn, project: project)
        listed = (listing.builtIn, listing.project)
        fillSchemePopup()
        schemeNote.update(listing)
        refresh()
    }

    /// The tag of the Choose BED File item, whose title names the chosen file once there is one.
    private static let bedItemTag = 1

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

    /// Shows the rows for the tiled protocol, and hides them and turns the box off for Standard import, which never
    /// runs the follow-up (lane L4), as the ONT folder import never does (review B2).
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
