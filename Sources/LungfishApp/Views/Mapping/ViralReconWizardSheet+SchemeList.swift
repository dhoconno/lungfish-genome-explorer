// ViralReconWizardSheet+SchemeList.swift - The Viral Recon wizard's primer scheme list
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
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

    var title: String {
        "\(bundle.manifest.displayName) (\(source == .builtIn ? "Built-in" : "Project"))"
    }

    var detail: String {
        let accession = bundle.manifest.canonicalAccession
        let reference = accession.isEmpty ? "SARS-CoV-2" : accession
        return "\(reference) · \(bundle.manifest.primerCount) primers · \(bundle.manifest.ampliconCount) amplicons"
    }

    /// The picker's schemes, the ones Viral Recon can use, in name order.
    static func listed(
        builtIn: [PrimerSchemeCapabilities.Entry],
        project: [PrimerSchemeCapabilities.Entry]
    ) -> [ViralReconWizardPrimerOption] {
        (builtIn.filter(\.capability.isUsable).map { Self(bundle: $0.scheme, source: .builtIn) }
            + project.filter(\.capability.isUsable).map { Self(bundle: $0.scheme, source: .project) })
            .sorted { $0.bundle.manifest.displayName.localizedStandardCompare($1.bundle.manifest.displayName) == .orderedAscending }
    }
}

/// The words under the wizard's scheme picker.
enum ViralReconWizardSchemeList {
    /// The line under the caption that opens the list of hidden project schemes.
    static let whyNotListedTitle = "Why isn't my scheme listed?"

    /// A project scheme the picker leaves out, with why.
    struct HiddenScheme: Equatable, Identifiable {
        let id: String
        let name: String
        let reason: String
    }

    /// The project schemes Viral Recon cannot use. Not built yet.
    static func hiddenSchemes(_ project: [PrimerSchemeCapabilities.Entry]) -> [HiddenScheme] {
        []
    }
}
