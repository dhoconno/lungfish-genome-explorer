// VariantDatabase+BundleChromosomes.swift - Which chromosome of a variant database the viewer shows on a bundle chromosome
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension VariantDatabase {
    /// How the chromosomes of this database sit on the chromosomes of a reference bundle, by the shared
    /// ``ChromosomeAliasResolver``. The viewer draws a variant track's calls through it, and Extract Sequence copies them
    /// through it, so the calls a region shows are the calls an extracted bundle keeps (EXTRACT-VARIANT-ZERO-CALL-ALIAS).
    /// It moved below the app from `SequenceViewerView.buildVariantChromosomeAliasMapWithLengthMatchNotes`, which keeps its
    /// log lines and its notes. It is nested, so the module's list of public types does not move.
    public struct BundleChromosomeMatch: Sendable, Equatable {
        /// The variant chromosome read for each bundle chromosome whose variant chromosome has another name, keyed by the
        /// bundle chromosome. Empty when every variant chromosome is named as a bundle chromosome.
        public let referenceToVariant: [String: String]
        /// The variant chromosomes placed by length alone, with no name, alias or version match.
        public let lengthMatched: Set<String>
        /// The variant chromosomes named as no bundle chromosome that no rule placed.
        public let unplaced: Set<String>

        public init(referenceToVariant: [String: String], lengthMatched: Set<String>, unplaced: Set<String>) {
            self.referenceToVariant = referenceToVariant
            self.lengthMatched = lengthMatched
            self.unplaced = unplaced
        }
    }

    /// The match of this database's chromosomes to `bundleChromosomes`. A variant chromosome named as a bundle chromosome
    /// needs no entry. The others go through the resolver with their `##contig` length, matched within 10 bp. With
    /// `includeMaxPositionFallback`, a chromosome with no `##contig` length stands on its furthest call, which is a lower
    /// bound of its length and so matches only within the resolver's proportional tolerance. The chromosomes go to the
    /// resolver in name order, so two lengths equally near one bundle chromosome resolve the same way in every caller.
    public func bundleChromosomeMatch(
        bundleChromosomes: [ChromosomeInfo], includeMaxPositionFallback: Bool
    ) -> BundleChromosomeMatch {
        let unmatched = Set(allChromosomes()).subtracting(bundleChromosomes.map(\.name))
        guard !unmatched.isEmpty else { return BundleChromosomeMatch(referenceToVariant: [:], lengthMatched: [], unplaced: []) }
        let contigLengths = contigLengths()
        let maxPositions = includeMaxPositionFallback ? chromosomeMaxPositions() : [:]
        let sources = unmatched.sorted().map { name in
            // The VCF's own ##contig length first, and the furthest call, a length proxy, only when there is none.
            ChromosomeAliasResolver.SourceChromosome(name: name, length: contigLengths[name] ?? maxPositions[name].map(Int64.init))
        }
        let resolver = ChromosomeAliasResolver.build(
            bundleChromosomes: bundleChromosomes,
            sourceChromosomes: sources,
            lengthConfig: ChromosomeAliasResolver.LengthMatchingConfig(
                exactTolerance: 10, allowProportionalMatch: includeMaxPositionFallback
            )
        )
        let placed = Set(resolver.referenceToSource.values)
        return BundleChromosomeMatch(
            referenceToVariant: resolver.referenceToSource,
            lengthMatched: resolver.lengthMatchedSources.intersection(placed),
            unplaced: unmatched.subtracting(placed)
        )
    }

    /// Where the viewer shows this database's calls for one bundle chromosome, after both of its passes.
    public struct ViewerPlacement: Sendable, Equatable {
        /// The variant chromosome whose calls the viewer shows on the bundle chromosome, or nil when it shows none there.
        public let shownChromosome: String?
        /// The variant chromosomes, in name order, whose calls the viewer shows on no bundle chromosome.
        public let unplacedChromosomes: [String]
    }

    /// The viewer's placement for the bundle chromosome `bundleChromosome`, given by its name or one of its aliases. The
    /// viewer reads the variant chromosome its first pass places by name and `##contig` length, else the one its second pass
    /// places by the furthest call as well (`SequenceViewerView.warmVariantChromosomeAliasesAsync`), else the bundle
    /// chromosome's own name, which shows calls only when this database holds that name.
    public func viewerPlacement(
        ofBundleChromosome bundleChromosome: String, bundleChromosomes: [ChromosomeInfo]
    ) -> ViewerPlacement {
        let canonical = bundleChromosomes.first {
            $0.name == bundleChromosome || $0.aliases.contains(bundleChromosome)
        }?.name ?? bundleChromosome
        let named = bundleChromosomeMatch(bundleChromosomes: bundleChromosomes, includeMaxPositionFallback: false)
        let measured = bundleChromosomeMatch(bundleChromosomes: bundleChromosomes, includeMaxPositionFallback: true)
        let held = Set(allChromosomes())
        let shown = named.referenceToVariant[canonical] ?? measured.referenceToVariant[canonical]
            ?? (held.contains(canonical) ? canonical : nil)
        let placedAnywhere = Set(named.referenceToVariant.values).union(measured.referenceToVariant.values)
        return ViewerPlacement(
            shownChromosome: shown,
            unplacedChromosomes: measured.unplaced.subtracting(placedAnywhere).sorted()
        )
    }
}
