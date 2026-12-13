// FastqCommand+BarcodeKit.swift - Barcode kit help texts and lookup shared by the demultiplex and scout leaves
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishIO
import LungfishWorkflow

// MARK: - Helpers

let barcodeKitIDsHelpText = BarcodeKitRegistry.builtinKits()
    .map(\.id)
    .joined(separator: ", ")

let barcodeDefinitionFormatHelpText = """
Custom definitions can be CSV, TSV, or whitespace text with columns id,sequence[,secondary_sequence][,sample_name]; a header line may name the columns instead (id,sequence,sample_name). Example: FLD0001<TAB>GTATCGTCGT.
"""

let barcodeKitHelpText = """
Barcode kit: \(barcodeKitIDsHelpText), or path to custom CSV/TSV/text barcode definition. \(barcodeDefinitionFormatHelpText)
"""

func resolveBarcodeKitArgument(_ kit: String) throws -> (definition: BarcodeKitDefinition, customURL: URL?, customData: Data?) {
    if let builtin = BarcodeKitRegistry.kit(byID: kit) {
        return (builtin, nil, nil)
    }
    if FileManager.default.fileExists(atPath: kit) {
        let csvURL = URL(fileURLWithPath: kit)
        let name = csvURL.deletingPathExtension().lastPathComponent
        // Read once, so a demultiplexing run keeps the bytes it searched with (L8, `DemultiplexDefinitionCopy`).
        let data = try Data(contentsOf: csvURL)
        return (try BarcodeKitRegistry.loadCustomKit(data: data, name: name), csvURL, data)
    }
    throw ValidationError(
        "Unknown barcode kit '\(kit)'. Use one of: \(barcodeKitIDsHelpText), "
        + "or a path to a custom CSV/TSV/text barcode definition. "
        + "Expected columns: id,sequence[,secondary_sequence][,sample_name]."
    )
}
