// AffectedResults+VariantAliasExtraction.swift - The affected row of an extraction that left out calls the viewer shows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension AffectedResults {
    /// EXTRACT-VARIANT-ZERO-CALL-ALIAS (BIO S1, ruling BIO-UNDER-RATED item 5). From the first build that copied variant tracks
    /// into an extracted bundle (16259975f, build 255) up to 18228, Extract Sequence placed a VCF chromosome named otherwise
    /// than the reference by name, then by its furthest call within 20% of the length
    /// (`SequenceExtractionBundleBuilder.legacyVariantChromosomeAliases`). The viewer placed it by its `##contig` length within
    /// 10 bp as well, so a track whose calls lay in the first part of the sequence, such as MN908947.3 on an NC_045512.2
    /// bundle, showed calls in the region and copied none, and the bundle dropped the track with no word. 7bf49e7fa (build
    /// 18257) copies through the viewer's own placement (`VariantDatabase.viewerPlacement`). Its review fix 1ef337911 (18260)
    /// changes only which left-out track is named, not the calls a bundle keeps. The fix does not repair a bundle on open,
    /// since its calls were never copied. No route applies calls to the bases, so an extracted FASTA holds no such fault. Every
    /// older build read the old rule, so the first build is nil (``leftOutCallsTheViewerShows(_:)``).
    static let variantAliasExtractionRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "EXTRACT-VARIANT-ZERO-CALL-ALIAS", kinds: [.sequenceExtractionVariantChromosomeAlias], firstBuild: nil,
            lastBuild: 18228,
            sentence: "A variant track of the source reference names this chromosome by another name, such as MN908947.3 for "
                + "NC_045512.2, and the version that made this bundle left out that track's calls in the region with no "
                + "warning, though the viewer shows them.",
            whatToDo: "Extract the region again with this version, which copies the calls of that variant track inside the region.",
            fixCommit: "7bf49e7fa"
        ),
    ]

    /// Whether an extraction bundle's record left out the calls of a source variant track that the viewer shows in the
    /// recorded region (EXTRACT-VARIANT-ZERO-CALL-ALIAS), when all of these hold:
    /// - it names a source bundle (``extractedFromASourceBundle(_:)``), absolute as its `source_bundle` option, the input word
    ///   of `extract sequence` or the window's `--source-bundle`, and it did not join exons, which copies no variant track;
    /// - its options name the region, `chromosome`, `start` and `end`, 0-based and half open, as
    ///   `SequenceExtractionPipeline.extractionResolvedOptions` writes them (since d4d6b2bfd, build 9102);
    /// - a variant track of that bundle's manifest holds a call in the region on the variant chromosome the viewer shows on
    ///   the recorded chromosome (`VariantDatabase.viewerPlacement`), and the old rule did not read that chromosome.
    /// The old rule read the recorded chromosome and its `SequenceExtractionBundleBuilder.legacyVariantChromosomeAliases`, each
    /// also without the text after its first dot and with `chr` added or taken off, where the database holds the name
    /// (`VariantDatabase.extractRegion`). So a VCF that names the chromosome as the bundle does, or whose furthest call stood
    /// within 20% of the length, shows no row. A source or a database that cannot be read shows no row. It reads the source
    /// bundle's manifest and its variant databases read only.
    public static func leftOutCallsTheViewerShows(_ envelope: ProvenanceEnvelope) -> Bool {
        guard extractedFromASourceBundle(envelope), !askedForJoinedExons(envelope),
              let region = extractedRegion(envelope), region.start < region.end,
              let source = extractionSourceBundle(envelope) ?? windowSourceBundle(envelope),
              let manifest = try? BundleManifest.load(from: source),
              let chromosomes = manifest.genome?.chromosomes, !chromosomes.isEmpty else { return false }
        return manifest.variants.contains { track in
            guard let path = track.databasePath,
                  let database = try? VariantDatabase(url: source.appendingPathComponent(path)),
                  let shown = database.viewerPlacement(
                      ofBundleChromosome: region.chromosome, bundleChromosomes: chromosomes
                  ).shownChromosome else { return false }
            let held = database.allChromosomes()
            let legacy = SequenceExtractionBundleBuilder.legacyVariantChromosomeAliases(
                sourceChromosome: region.chromosome, sourceBundleChromosomes: chromosomes,
                variantChromosomes: held, variantChromosomeMaxPositions: database.chromosomeMaxPositions()
            )
            let read = Set(([region.chromosome] + legacy).flatMap(legacyNameExpansions)).intersection(held)
            return !read.contains(shown) && database.queryCount(chromosome: shown, start: region.start, end: region.end) > 0
        }
    }

    /// The region an extraction record names in its options, 0-based and half open, resolved options first.
    private static func extractedRegion(_ envelope: ProvenanceEnvelope) -> (chromosome: String, start: Int, end: Int)? {
        func option(_ key: String) -> ParameterValue? {
            envelope.options.resolvedDefaults[key] ?? envelope.options.explicit[key]
        }
        guard case .string(let chromosome)? = option("chromosome"), !chromosome.isEmpty,
              case .integer(let start)? = option("start"), case .integer(let end)? = option("end") else { return nil }
        return (chromosome, start, end)
    }

    /// The absolute `--source-bundle` of the window's own route, which names no `extract sequence` input word.
    private static func windowSourceBundle(_ envelope: ProvenanceEnvelope) -> URL? {
        extractionArgumentValues(of: ["--source-bundle"], in: envelope.argv).first { $0.hasPrefix("/") }
            .map { URL(fileURLWithPath: $0) }
    }

    /// A chromosome name and the names the old extraction also tried for it (`VariantDatabase.extractRegion`): without the
    /// text after the first dot, and with `chr` taken off or added.
    private static func legacyNameExpansions(_ name: String) -> [String] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var names = [trimmed]
        if let dot = trimmed.firstIndex(of: ".") { names.append(String(trimmed[..<dot])) }
        names.append(trimmed.hasPrefix("chr") ? String(trimmed.dropFirst(3)) : "chr" + trimmed)
        return names.filter { !$0.isEmpty }
    }
}
