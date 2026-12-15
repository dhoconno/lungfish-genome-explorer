// PrimerSchemePickerView.swift - Menu picker for primer scheme bundles
// Copyright (c) 2024 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import LungfishIO
import LungfishWorkflow

/// A standard menu picker for the single primer scheme choice, with an explicit folder chooser button. With the
/// PrimalScheme catalogue built in (F10) the built-in schemes are about a hundred, so they are grouped by organism and
/// ordered by upstream status, each item shows its amplicon size and status (``PrimerSchemePresentation``), the
/// project's schemes follow under their own heading, and a filter field narrows the list by name or organism.
struct PrimerSchemePickerView: View {
    let builtIn: [PrimerSchemeBundle]
    let projectLocal: [PrimerSchemeBundle]
    @Binding var selectedSchemeID: String?
    let onBrowse: () -> Void

    @State private var filter = ""

    /// The heading of the project's own schemes.
    static let projectHeading = "In This Project"
    /// The filter field shows once the lists hold more schemes than this.
    static let filterThreshold = 12

    /// An item's title: the display name, the amplicon size and the upstream status (``PrimerSchemePresentation/title(of:)``),
    /// as every scheme picker shows them. A deprecated scheme stays listed and its section puts it last.
    static func itemTitle(of scheme: PrimerSchemeBundle) -> String {
        PrimerSchemePresentation.title(of: scheme)
    }

    /// The picker's sections: one per organism of the built-in schemes, then the project's. A scheme the filter leaves
    /// out stays when it is the selected one, so the picker never loses its choice.
    static func sections(
        builtIn: [PrimerSchemeBundle], projectLocal: [PrimerSchemeBundle], filter: String, selected: String?
    ) -> [(title: String, schemes: [PrimerSchemeBundle])] {
        let keep = { (scheme: PrimerSchemeBundle) in
            scheme.manifest.name == selected || PrimerSchemePresentation.matches(scheme, filter: filter)
        }
        var sections = PrimerSchemePresentation.organismGroups(builtIn.filter(keep)).map { ($0.organism, $0.schemes) }
        let project = PrimerSchemePresentation.ordered(projectLocal.filter(keep))
        if !project.isEmpty { sections.append((projectHeading, project)) }
        return sections
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if builtIn.count + projectLocal.count > Self.filterThreshold {
                TextField("Filter schemes by name or organism", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                    .accessibilityIdentifier("primer-scheme-filter")
            }
            Picker("Primer Scheme", selection: $selectedSchemeID) {
                Text("Choose a primer scheme").tag(String?.none)
                ForEach(Self.sections(builtIn: builtIn, projectLocal: projectLocal, filter: filter,
                                      selected: selectedSchemeID), id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.schemes, id: \.manifest.name) { scheme in
                            Text(Self.itemTitle(of: scheme)).tag(Optional(scheme.manifest.name))
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("primer-scheme-picker")

            HStack {
                Button(action: onBrowse) {
                    Label("Choose Scheme…", systemImage: "folder")
                }
                .accessibilityIdentifier("primer-scheme-browse-button")

                if let selectedScheme {
                    Text(selectedScheme.manifest.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var selectedScheme: PrimerSchemeBundle? {
        guard let selectedSchemeID else { return nil }
        return (builtIn + projectLocal).first { $0.manifest.name == selectedSchemeID }
    }
}
