// FASTQImportProtocolControls.swift - The Import FASTQ sheet's Import Protocol popup and the tiled protocol's note
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishKit
import LungfishWorkflow

/// The Import Protocol popup, the first row of the sheet's stack (lane L4 TILED-PROTOCOL), and the line under the
/// downsample rows. The protocols are data in the recipe registry (``RecipeRegistryV2/importProtocols()``).
///
/// - Standard import, the default, shows the recipe checkbox and popup and no downsample rows.
/// - Tiled (overlapping) amplicons hides the recipe rows and turns the recipe off, shows Quality Binning at None (keep
///   every score), and shows the downsample rows with their box off and one line under them.
///
/// A sheet whose recipes need a barcode definition, the ONT run-folder import, offers only Standard import.
@MainActor
final class FASTQImportProtocolControls: NSObject {
    static let labelText = "Import Protocol:"
    /// The line under the downsample rows while the tiled protocol is chosen.
    static let noteText = "The imported sample stays as it is, and the capped reads appear beneath it."

    let label = NSTextField(labelWithString: labelText)
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    let noteLabel = NSTextField(wrappingLabelWithString: noteText)
    /// The popup's row, with its label in the sheet's label column.
    private(set) lazy var row = FASTQImportSheetLayout.labelledRow(label, [popup])

    /// Called after the person picks another protocol.
    var onChange: (() -> Void)?

    private var protocols: [RecipeRegistryV2.ImportProtocol]

    /// `protocols` are the registry's, with Standard import first even when no protocols file loads.
    init(protocols: [RecipeRegistryV2.ImportProtocol] = RecipeRegistryV2.importProtocols()) {
        let standard = protocols.first { $0.id == RecipeRegistryV2.ImportProtocol.standardID } ?? .standard
        self.protocols = [standard] + protocols.filter { $0.id != standard.id }
        super.init()
        fillPopup()
        popup.font = .systemFont(ofSize: 12)
        popup.target = self
        popup.action = #selector(protocolChosen(_:))
        popup.setAccessibilityLabel("Import Protocol")
        popup.setAccessibilityIdentifier("fastq-import-protocol")
        popup.applyLungfishHelp(LungfishHelpContent.fastqImportProtocol)
        noteLabel.font = .systemFont(ofSize: 11)
        noteLabel.textColor = .secondaryLabelColor
        noteLabel.maximumNumberOfLines = 0
        noteLabel.preferredMaxLayoutWidth = 480
        noteLabel.isHidden = true
    }

    private func fillPopup() {
        popup.removeAllItems()
        for item in protocols {
            popup.addItem(withTitle: item.name)
            popup.lastItem?.representedObject = item.id
        }
        popup.selectItem(at: 0)
        popup.isEnabled = protocols.count > 1
    }

    /// The protocol the popup shows.
    var selected: RecipeRegistryV2.ImportProtocol {
        let index = popup.indexOfSelectedItem
        return protocols.indices.contains(index) ? protocols[index] : protocols[0]
    }

    /// Whether the chosen protocol is Tiled (overlapping) amplicons.
    var isTiled: Bool { selected.id == RecipeRegistryV2.ImportProtocol.tiledAmpliconsID }

    /// Leaves Standard import as the one item, for a sheet whose recipes need a barcode definition.
    func offerOnlyStandard() {
        protocols = [protocols[0]]
        fillPopup()
    }

    /// Picks the protocol of an id, as a choice in the popup does. Returns false when the popup offers no such protocol.
    @discardableResult
    func choose(_ id: String) -> Bool {
        guard let index = protocols.firstIndex(where: { $0.id == id }) else { return false }
        popup.selectItem(at: index)
        onChange?()
        return true
    }

    /// Shows the rows of the chosen protocol. The tiled protocol hides the recipe checkbox and turns it off, so the
    /// recipe's rows, settings and red lines clear, and it shows the downsample rows and the note. Standard import
    /// hides the downsample rows and turns their box off, so their red line clears.
    func showRows(recipeCheckbox: NSButton, downsample: FASTQImportAmpliconDownsampleControls) {
        let tiled = isTiled
        if tiled { recipeCheckbox.state = .off }
        recipeCheckbox.isHidden = tiled
        downsample.setAvailable(tiled)
        noteLabel.isHidden = !tiled
    }

    @objc private func protocolChosen(_ sender: NSPopUpButton) { onChange?() }
}
