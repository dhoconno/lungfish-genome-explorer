// PrimerSchemePickerListing.swift - What a primer scheme picker lists for one reader, and what it leaves out
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishWorkflow

/// The schemes one picker lists for one reader of primer schemes, and the ones it leaves out with the reason (L7
/// SCHEME-PICKERS). The answers come from ``PrimerSchemeCapabilities``, as the Viral Recon wizard's list does, so a picker
/// never lists a scheme its run then refuses. Three pickers hold one: the BAM primer trim picker and the Search & Subsetting
/// picker (both ``PrimerSchemePickerView``) and the Import FASTQ sheet's popup (``FASTQImportAmpliconDownsampleControls``).
struct PrimerSchemePickerListing {
    /// A scheme the picker leaves out, with the reason ``PrimerSchemeCapabilities`` gives.
    typealias LeftOut = ViralReconWizardSchemeList.HiddenScheme

    /// The built-in schemes the reader can use, in the order given.
    let builtIn: [PrimerSchemeBundle]
    /// The project's schemes the reader can use, in the order given.
    let project: [PrimerSchemeBundle]
    /// Every scheme left out with its reason, the built-in ones first and then the project's, each group in name order.
    let leftOut: [LeftOut]
    /// How many of ``leftOut`` are project schemes, for "N project schemes are left out."
    let leftOutProjectCount: Int

    /// The one line in view beside the link (README, Where words go, place 1, L6 review UX SF3): how many schemes the picker
    /// leaves out, built-in and project, as many as the opened list names. Nil when none is left out.
    var leftOutWords: String? {
        let builtInCount = leftOut.count - leftOutProjectCount
        guard builtInCount > 0 else { return ViralReconWizardSchemeList.leftOutWords(leftOutProjectCount) }
        let builtInWords = builtInCount == 1 ? "1 built-in scheme" : "\(builtInCount) built-in schemes"
        switch leftOutProjectCount {
        case 0: return builtInCount == 1 ? "\(builtInWords) is left out." : "\(builtInWords) are left out."
        case 1: return "\(builtInWords) and 1 project scheme are left out."
        default: return "\(builtInWords) and \(leftOutProjectCount) project schemes are left out."
        }
    }

    init(builtIn: [PrimerSchemeCapabilities.Entry], project: [PrimerSchemeCapabilities.Entry]) {
        self.builtIn = builtIn.filter(\.capability.isUsable).map(\.scheme)
        self.project = project.filter(\.capability.isUsable).map(\.scheme)
        let projectLeftOut = ViralReconWizardSchemeList.hiddenSchemes(project)
        leftOut = ViralReconWizardSchemeList.hiddenSchemes(builtIn) + projectLeftOut
        leftOutProjectCount = projectLeftOut.count
    }

    /// The caption under the BAM primer trim picker. The other pickers need none, since every built-in scheme reads with the
    /// downsampler's reader.
    static func caption(for consumer: PrimerSchemeConsumer) -> String? {
        switch consumer {
        case .bamTrim: return "Only schemes on one sequence, with a direction for every primer, are listed."
        case .downsample, .viralRecon: return nil
        }
    }

    /// The listing of `builtIn` and `project` for `consumer`, worked out off the main actor. The answers for the real
    /// built-in list are kept for the run of the app (``PrimerSchemeCapabilities/builtInCapabilities(for:)``).
    static func load(
        consumer: PrimerSchemeConsumer, builtIn: [PrimerSchemeBundle], project: [PrimerSchemeBundle]
    ) async -> PrimerSchemePickerListing {
        let builtInEntries: [PrimerSchemeCapabilities.Entry]
        if !builtIn.isEmpty, builtIn.map(\.url) == AmpliconPrimerSchemeResolver.builtInSchemes().map(\.url) {
            builtInEntries = await PrimerSchemeCapabilities.builtInCapabilities(for: consumer)
        } else {
            builtInEntries = await PrimerSchemeCapabilities.capabilities(of: builtIn, for: consumer)
        }
        let projectEntries = await PrimerSchemeCapabilities.capabilities(of: project, for: consumer)
        return PrimerSchemePickerListing(builtIn: builtInEntries, project: projectEntries)
    }

    /// The words that refuse a scheme the person chose with Choose Scheme, nil when `consumer` can use it. The scheme was
    /// never in the picker's list, so the refusal says why and what to do next.
    static func chosenSchemeRefusal(_ scheme: PrimerSchemeBundle, for consumer: PrimerSchemeConsumer) async -> String? {
        let entries = await PrimerSchemeCapabilities.capabilities(of: [scheme], for: consumer)
        guard let reason = entries.first?.capability.reason else { return nil }
        return "\(readerName(consumer)) cannot use \(scheme.manifest.displayName). \(reason) Choose another scheme."
    }

    private static func readerName(_ consumer: PrimerSchemeConsumer) -> String {
        switch consumer {
        case .bamTrim: return "Primer trim"
        case .downsample: return "Downsampling per amplicon"
        case .viralRecon: return "Viral Recon"
        }
    }
}
