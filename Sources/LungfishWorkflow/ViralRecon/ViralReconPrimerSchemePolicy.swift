// ViralReconPrimerSchemePolicy.swift - Which primer schemes Viral Recon can use
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

/// Viral Recon maps reads to MN908947.3 (``ViralReconReferenceCatalog``), so it can use a primer scheme only when every
/// contig the scheme's primers sit on is that genome or a declared equivalent. With the PrimalScheme catalogue built in
/// (F10) most built-in schemes are for other organisms, so the wizard lists the usable ones and says why the rest are
/// missing.
public enum ViralReconPrimerSchemePolicy {
    /// The caption under the wizard's scheme picker.
    public static let listedSchemesNote = "Only SARS-CoV-2 schemes on MN908947.3 are listed, because Viral Recon maps "
        + "reads to that genome."

    /// True when every contig of the scheme is MN908947.3 or an equivalent accession.
    public static func isUsable(_ manifest: PrimerSchemeManifest) -> Bool {
        let contigs = manifest.referenceFasta?.contigs.map(\.name) ?? []
        let names = contigs.isEmpty ? [manifest.canonicalAccession] : contigs
        let genome = [ViralReconReferenceCatalog.canonicalAccession] + ViralReconReferenceCatalog.equivalentAccessions.sorted()
        return names.allSatisfy { name in genome.contains { PrimerSchemeResolver.accessionsMatch($0, name) } }
    }
}
