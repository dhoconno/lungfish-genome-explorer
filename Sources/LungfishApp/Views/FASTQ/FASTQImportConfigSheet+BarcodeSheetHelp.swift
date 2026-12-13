// FASTQImportConfigSheet+BarcodeSheetHelp.swift - The words of the Import FASTQ sheet's barcode sheet help button
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

extension FASTQImportConfigSheet {
    public nonisolated static func barcodeSheetHelpText(for recipe: FASTQImportSheetRecipeOption) -> String {
        switch recipe.id {
        case FASTQImportSheetRecipeOption.ontPacBioBarcodeDemux.id:
            return [
                "PacBio barcode-pair sheet",
                "",
                "CSV or TSV with one row per sample.",
                "",
                "Required columns:",
                "sample_id, barcode_1, barcode_2",
                "",
                "Example:",
                "LN94, bc1001, bc1021",
                "",
                "Headerless rows in the same order are also accepted. Built-in PacBio Sequel 16 v3, Sequel 96 v2, and Sequel 384 v1 barcode IDs are supported. The selected sheet is recorded in import provenance.",
            ].joined(separator: "\n")
        case FASTQImportSheetRecipeOption.ontFluidigmSampleSplit.id:
            return [
                "Fluidigm sample sheet",
                "",
                "CSV or TSV with one row per sample.",
                "",
                "Required columns:",
                "sample, barcode",
                "",
                "Example:",
                "DW472, FLD0001",
                "",
                "Barcode values may be Fluidigm IDs or barcode sequences. The selected sheet is recorded in import provenance.",
            ].joined(separator: "\n")
        default:
            return [
                "Barcode sheet",
                "",
                "CSV or TSV with one row per sample.",
                "",
                "Include sample identifiers and the barcode columns required by the selected recipe. The selected sheet is recorded in import provenance.",
            ].joined(separator: "\n")
        }
    }
}
