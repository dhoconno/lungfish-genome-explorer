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
    ///
    /// With `ownReference`, for a run that names its own `fasta` or a `genome` other than MN908947.3, the pipeline checks
    /// the BED's sequences against that reference, so only a primer line of no strand whose name gives no direction is
    /// refused. The run's launch gives every other strandless line the strand its name gives, and cannot give that one any
    /// (L6 review BIO SF1 and backlog 5).
    public static func runRefusal(primerBEDAt url: URL, ownReference: Bool = false) -> String? {
        let reference = ViralReconReferenceCatalog.canonicalAccession
        let found: PrimerSchemeRefusal?
        if ownReference {
            found = (try? String(contentsOf: url, encoding: .utf8))
                .flatMap { PrimerSchemeResolver.strandlessPrimerLines(in: $0).undirected.first }
                .map { .primerWithoutDirection(primer: $0.name, line: $0.line) }
        } else {
            found = PrimerSchemeCapabilities.capability(ofBEDAt: url, for: .viralRecon).refusal
        }
        guard let refusal = found else { return nil }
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
        let listed = names.joined(separator: ", ")
        // The wizard's staging renames NC_045512.2 and the other declared names of the genome. This command renames
        // nothing, so for such a BED the way out is to write the reference's name in column 1 (L6 review UX SF2).
        if names.allSatisfy(PrimerSchemeCapabilities.stagingRenamesToReference) {
            return "Viral Recon did not run. The primer BED names \(listed), and this command does not rename "
                + "sequences. Write \(reference), the same genome, in column 1 of the BED and run again."
        }
        return "Viral Recon did not run. The primer BED names \(listed). Viral Recon in Lungfish maps reads to "
            + "SARS-CoV-2 (\(reference)) only. Choose a SARS-CoV-2 primer scheme on \(reference)."
    }
}
