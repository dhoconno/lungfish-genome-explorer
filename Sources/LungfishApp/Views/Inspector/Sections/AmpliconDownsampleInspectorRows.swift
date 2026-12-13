// AmpliconDownsampleInspectorRows.swift - The Inspector rows of a Downsample per Amplicon child
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import LungfishIO
import LungfishKit

/// Reads per amplicon, Amplicons and Seed, under the derivative card of a Downsample per Amplicon child. A record
/// written before the command kept these values shows "Not recorded" in their place, never a default.
enum AmpliconDownsampleInspectorRows {
    static let notRecorded = "Not recorded"

    /// The rows, label and value, or nil for an operation of another kind.
    static func rows(for operation: FASTQDerivativeOperation) -> [(label: String, value: String)]? {
        guard operation.kind == .ampliconDownsample else { return nil }
        let parameters = operation.ampliconDownsample
        return [
            ("Reads per amplicon", parameters.map { "\($0.groupedCap) \($0.unitNounPlural)" } ?? notRecorded),
            ("Amplicons", parameters.map { FASTQAmpliconDownsampleParameters.grouped($0.amplicons) } ?? notRecorded),
            ("Seed", operation.randomSeed.map(String.init) ?? notRecorded),
        ]
    }
}

/// The rows as the Inspector's derivative section lays out its own metadata rows.
struct AmpliconDownsampleInspectorRowsView: View {
    let operation: FASTQDerivativeOperation

    var body: some View {
        if let rows = AmpliconDownsampleInspectorRows.rows(for: operation) {
            ForEach(rows, id: \.label) { row in
                HStack(alignment: .top, spacing: 8) {
                    Text(row.label)
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(.secondary)
                        .frame(width: 100, alignment: .trailing)
                    Text(row.value)
                        .font(LungfishInspectorStyle.controlFont)
                        .foregroundStyle(row.value == AmpliconDownsampleInspectorRows.notRecorded ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
