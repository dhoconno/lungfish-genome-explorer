// ViralReconPrimerSchemePolicy.swift - Which primer schemes Viral Recon can use
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Viral Recon maps reads to MN908947.3 (``ViralReconReferenceCatalog``), so it can use a primer scheme only when every
/// contig the scheme's primers sit on is that genome or a declared equivalent. With the PrimalScheme catalogue built in
/// (F10) most built-in schemes are for other organisms, so the wizard lists the usable ones and says why the rest are
/// missing. The decision is ``PrimerSchemeCapabilities``'s, which the wizard and `workflow run nf-core/viralrecon` ask
/// too (L6 SCHEME-CAPS).
public enum ViralReconPrimerSchemePolicy {
    /// The caption under the wizard's scheme picker.
    public static let listedSchemesNote = "Only SARS-CoV-2 schemes on MN908947.3 are listed, because Viral Recon maps "
        + "reads to that genome."

    /// True when Viral Recon can use the scheme of `manifest`, judged from the manifest alone, with no file read.
    public static func isUsable(_ manifest: PrimerSchemeManifest) -> Bool {
        PrimerSchemeCapabilities.capability(of: manifest, bedURL: nil, for: .viralRecon).isUsable
    }

    /// The refusal of `workflow run nf-core/viralrecon` for the primer BED at `url`, nil when Viral Recon can use it.
    /// Nothing in the run renames a sequence, so the BED must sit on MN908947.3 itself.
    public static func runRefusal(primerBEDAt url: URL) -> String? {
        let reference = ViralReconReferenceCatalog.canonicalAccession
        guard let refusal = PrimerSchemeCapabilities.capability(ofBEDAt: url, for: .viralRecon).refusal else { return nil }
        let names: [String]
        switch refusal {
        case .severalSequences(let sequences):
            names = sequences
        case .otherGenome(let name), .consensusSequence(let name):
            names = [name]
        case .unreadable(let detail):
            return "Viral Recon did not run. \(detail)"
        case .primerWithoutDirection(let primer, let line):
            return "Viral Recon did not run. Primer \(primer) on line \(line) of the primer BED has no strand, and its "
                + "name ends in no direction such as _LEFT. Add + or - as column 6 and run again."
        }
        return "Viral Recon did not run. The primer BED names \(names.joined(separator: ", ")), and Viral Recon in "
            + "Lungfish maps reads to SARS-CoV-2 (\(reference)) only. Choose a SARS-CoV-2 primer scheme on \(reference)."
    }
}
