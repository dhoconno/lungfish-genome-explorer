// PrimerSchemeLeftOutNote.swift - The caption and "Why isn't my scheme listed?" line under a scheme picker
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI

/// The caption and the "Why isn't my scheme listed?" line under a scheme picker (L7), in the look of the Viral Recon wizard's
/// (``ViralReconHiddenSchemesView``) and with its words (``ViralReconWizardSchemeList``). Beside the link, the count of the
/// schemes left out, built-in and project, appears when any is ("10 built-in schemes are left out."). Clicking the link shows
/// each scheme left out with its reason, and clicking again hides them. VoiceOver reads whether the list is open. Each picker
/// gives its own identifier.
struct PrimerSchemeLeftOutNote: View {
    let caption: String?
    let leftOut: [PrimerSchemePickerListing.LeftOut]
    let words: String?
    let identifier: String
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption {
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let words {
                    Text(words).font(.caption).foregroundStyle(.secondary)
                }
                Button(ViralReconWizardSchemeList.whyNotListedTitle) { isExpanded.toggle() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier(identifier)
            }
            if isExpanded {
                if leftOut.isEmpty {
                    Text(ViralReconWizardSchemeList.noneHidden).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(leftOut) { scheme in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(scheme.name).font(.caption)
                        Text(scheme.reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
