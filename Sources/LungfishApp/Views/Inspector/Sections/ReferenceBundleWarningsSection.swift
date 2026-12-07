// ReferenceBundleWarningsSection.swift - A reference bundle's manifest warnings, in view in its Document tab
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import SwiftUI

extension MHCReferenceBundleWarningRow {

    /// A manifest warning as the Inspector shows it: its words, and a line of its record, feature and location.
    init(_ warning: BundleWarning) {
        let context = [
            warning.recordIdentifier.map { "Record: \($0)" },
            warning.featureType.map { "Feature: \($0)" },
            warning.sourceLocation.map { "Location: \($0)" },
        ].compactMap { $0 }.joined(separator: " • ")
        self.init(message: warning.message, context: context)
    }
}

/// The warnings a reference bundle's manifest keeps, such as a feature cut at the end of its sequence
/// (GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED, C-CLIP review R1). They sit in view under the bundle's header, never
/// behind a disclosure or a help tag (design system, Where words go 1). Each warning is one VoiceOver element that reads
/// its words and then its context line, the order the row shows and the Copy text lists (UX 5). A bundle with no
/// warnings shows nothing here, so it displays as before.
struct ReferenceBundleWarningsSection: View {
    let rows: [MHCReferenceBundleWarningRow]

    init(warnings: [BundleWarning]) {
        rows = warnings.map(MHCReferenceBundleWarningRow.init)
    }

    static let title = "Import Warnings"

    /// What VoiceOver reads for a row: its words, then its record and feature.
    static func spokenText(_ row: MHCReferenceBundleWarningRow) -> String {
        [row.message, row.context].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The Copy text of `rows`: each warning's words and its context line, in the order they show, a blank line apart.
    static func copyText(_ rows: [MHCReferenceBundleWarningRow]) -> String {
        rows.map { [$0.message, $0.context].filter { !$0.isEmpty }.joined(separator: "\n") }.joined(separator: "\n\n")
    }

    var body: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label(Self.title, systemImage: "exclamationmark.triangle.fill")
                    .font(LungfishInspectorStyle.controlFont.weight(.semibold))
                    .foregroundStyle(.orange)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.message)
                            .font(LungfishInspectorStyle.controlFont)
                            .fixedSize(horizontal: false, vertical: true)
                        if !row.context.isEmpty {
                            Text(row.context)
                                .font(LungfishInspectorStyle.controlFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Self.spokenText(row))
                    .accessibilityIdentifier("reference-bundle-warning-\(index)")
                    .contextActions([
                        .command("Copy Warning") { Self.copy(Self.copyText([row])) },
                        .command("Copy All Warnings") { Self.copy(Self.copyText(rows)) },
                    ])
                }
            }
        }
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
