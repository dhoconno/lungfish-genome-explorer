// TaxonTree+BlastTaxonomy.swift - The clade and genus relatives BLAST hits are judged against
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension TaxonTree {

    /// The taxonomy BLAST verification judges hits against for `taxId`.
    ///
    /// - The clade is judged at species level. Its root is the taxon's nearest
    ///   species-rank ancestor in this tree, or the taxon itself when it is at
    ///   species rank or has no species above it, and the clade is that root
    ///   and every descendant in this tree. A report codes a no-rank node below
    ///   a species `S1`, `S2` and so on, which is not `.species`, so a claim on
    ///   such a node reaches the binomial species (BIO-BLAST-CLADE Q3).
    /// - The related set is the rest of the taxon's genus in this tree (the
    ///   nearest genus-rank ancestor and its descendants, minus the clade),
    ///   with the genus name leading the related names. A taxon at or above
    ///   genus rank has no relatives.
    ///
    /// With NCBI Taxonomy installed (`taxonomyDirectory`, the folder of its `nodes.dmp` and `names.dmp`), the clade
    /// is judged as the NAO-MGS, EsViritu, TaxTriage and NVD routes judge theirs
    /// (``NCBITaxonomyLineage/blastTaxonomyContext(of:names:taxonomyDirectory:limit:)``): the dump's clade IDs join the
    /// tree's, and a clade name that a taxon of another species holds judges nothing, so a Woolly monkey hepatitis B
    /// virus record does not support a Hepatitis B virus row by name (BLAST-NAME-PHRASE-LEAK, BIO-BLAST ruling B). The
    /// relatives are then the tree's genus members outside that joined clade. With no directory, or a dump that does
    /// not hold `taxId`, the context is the tree's alone.
    ///
    /// A taxon missing from the tree yields a clade of just `taxId`. The context's basis is `species` only when the dump
    /// gave a lineage. The tree alone cannot tell a record of another species whose name holds a clade name, so with no
    /// lineage the basis is `rowTaxId` and the verification gives no verdict, while the tree's IDs, names and relatives
    /// stay in the record (UX-BLAST-NOTAX item 3). Reading the dump walks whole files, so a caller with a directory calls
    /// this off the main actor.
    public func blastTaxonomyContext(for taxId: Int, taxonomyDirectory: URL? = nil) -> BlastTaxonomyContext {
        guard let node = node(taxId: taxId) else {
            return BlastTaxonomyContext(cladeTaxIds: [taxId], basis: .rowTaxId)
        }
        var root = node
        var ancestor = node.rank == .species ? nil : node.parent
        while let current = ancestor, current.rank != .genus {
            if current.rank == .species {
                root = current
                break
            }
            ancestor = current.parent
        }
        // A species named "... sp." is NCBI's catch-all for records whose species nobody named, so it roots no clade, as in
        // the dump (BLAST-KRAKEN-CATCHALL). A claim below it is judged at the claimed taxon and its own descendants, and a
        // claim on it keeps none of its children, since they need not be one species.
        // `allDescendants()` starts with the node itself, so the root is in the clade.
        let clade: [TaxonNode]
        if root.name.hasSuffix(" sp.") {
            clade = root.taxId == node.taxId ? [node] : node.allDescendants()
        } else {
            clade = root.allDescendants()
        }
        let treeNames = Array(Set(clade.map(\.name))).sorted()
        let lineage = NCBITaxonomyLineage.blastTaxonomyContext(
            of: taxId, names: treeNames, taxonomyDirectory: taxonomyDirectory
        )
        let cladeIds = Set(clade.map(\.taxId)).union(lineage?.cladeTaxIds ?? [])
        let cladeNames = lineage?.cladeNames ?? treeNames
        let basis: BlastTaxonomyContext.Basis = lineage == nil ? .rowTaxId : .species

        var genus: TaxonNode?
        var cursor: TaxonNode? = node.parent
        while let current = cursor {
            if current.rank == .genus {
                genus = current
                break
            }
            cursor = current.parent
        }
        guard node.rank != .genus, let genus else {
            return BlastTaxonomyContext(cladeTaxIds: cladeIds, cladeNames: cladeNames, basis: basis)
        }

        let relatives = genus.allDescendants().filter { !cladeIds.contains($0.taxId) }
        let relatedNames = [genus.name] + Array(Set(relatives.map(\.name)).subtracting([genus.name])).sorted()
        return BlastTaxonomyContext(
            cladeTaxIds: cladeIds,
            cladeNames: cladeNames,
            relatedTaxIds: Set(relatives.map(\.taxId)),
            relatedNames: relatedNames,
            basis: basis
        )
    }
}
