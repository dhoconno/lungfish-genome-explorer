// ViralReconWizardSheet+SchemeList.swift - The Viral Recon wizard's primer scheme list
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import LungfishIO
import LungfishWorkflow

/// One scheme in the Viral Recon wizard's picker, built in or from the project.
struct ViralReconWizardPrimerOption: Identifiable {
    enum Source {
        case builtIn
        case project
    }

    let bundle: PrimerSchemeBundle
    let source: Source

    var id: String {
        bundle.url.absoluteString
    }

    /// The title every scheme picker shows, with the amplicon size and upstream status
    /// (``PrimerSchemePresentation/title(of:)``), and "(Project)" after a scheme of the project
    /// (VIRALRECON-WIZARD-SCHEMES-NO-STATUS-LABEL).
    var title: String {
        let title = PrimerSchemePresentation.title(of: bundle)
        return source == .project ? "\(title) (Project)" : title
    }

    var detail: String {
        let accession = bundle.manifest.canonicalAccession
        let reference = accession.isEmpty ? "SARS-CoV-2" : accession
        return "\(reference) · \(bundle.manifest.primerCount) primers · \(bundle.manifest.ampliconCount) amplicons"
    }

    /// The picker's schemes, the ones Viral Recon can use. They go in upstream status order, so validated schemes come
    /// first and deprecated ones stay listed but come last (``PrimerSchemePresentation/statusRank(_:)``), then in name
    /// order, a built-in scheme before a project scheme of the same name.
    static func listed(
        builtIn: [PrimerSchemeCapabilities.Entry],
        project: [PrimerSchemeCapabilities.Entry]
    ) -> [ViralReconWizardPrimerOption] {
        let options = builtIn.filter(\.capability.isUsable).map { Self(bundle: $0.scheme, source: .builtIn) }
            + project.filter(\.capability.isUsable).map { Self(bundle: $0.scheme, source: .project) }
        return options.sorted { left, right in
            let leftRank = PrimerSchemePresentation.statusRank(left.bundle.manifest.catalogue?.status)
            let rightRank = PrimerSchemePresentation.statusRank(right.bundle.manifest.catalogue?.status)
            if leftRank != rightRank { return leftRank < rightRank }
            switch left.bundle.manifest.displayName.localizedStandardCompare(right.bundle.manifest.displayName) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return left.source == .builtIn && right.source == .project
            }
        }
    }
}

/// The words under the wizard's scheme picker.
enum ViralReconWizardSchemeList {
    /// The line under the caption that opens the list of hidden project schemes.
    static let whyNotListedTitle = "Why isn't my scheme listed?"
    /// Shown under that line when Viral Recon can use every scheme of the project.
    static let noneHidden = "Every primer scheme in this project is listed."
    static let whyNotListedIdentifier = "viral-recon-why-scheme-not-listed"

    /// The one line in view when project schemes are left out, beside the link that names them (README, Where words go,
    /// place 1, L6 review UX SF3).
    static func leftOutWords(_ count: Int) -> String? {
        switch count {
        case 0: return nil
        case 1: return "1 project scheme is left out."
        default: return "\(count) project schemes are left out."
        }
    }

    /// A project scheme the picker leaves out, with why.
    struct HiddenScheme: Equatable, Identifiable {
        let id: String
        let name: String
        let reason: String
    }

    /// The project schemes Viral Recon cannot use, in name order, each with the reason
    /// ``PrimerSchemeCapabilities`` gives, such as "Its primers sit on MT903344.1, not MN908947.3.".
    static func hiddenSchemes(_ project: [PrimerSchemeCapabilities.Entry]) -> [HiddenScheme] {
        project
            .compactMap { entry in
                entry.capability.reason.map {
                    HiddenScheme(id: entry.scheme.url.absoluteString, name: entry.scheme.manifest.displayName, reason: $0)
                }
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// The "Why isn't my scheme listed?" line under the picker's caption, after the count of project schemes the picker leaves
/// out when there are any. Clicking it shows each of them, with the reason, and clicking again hides them. VoiceOver reads
/// whether the list is open.
struct ViralReconHiddenSchemesView: View {
    let hidden: [ViralReconWizardSchemeList.HiddenScheme]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let words = ViralReconWizardSchemeList.leftOutWords(hidden.count) {
                    Text(words).font(.caption).foregroundStyle(.secondary)
                }
                Button(ViralReconWizardSchemeList.whyNotListedTitle) { isExpanded.toggle() }
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier(ViralReconWizardSchemeList.whyNotListedIdentifier)
            }
            if isExpanded {
                if hidden.isEmpty {
                    Text(ViralReconWizardSchemeList.noneHidden).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(hidden) { scheme in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(scheme.name).font(.caption)
                        Text(scheme.reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
