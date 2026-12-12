// AffectedResults+GFF3ExportAndChip.swift - The GFF3 export and merge rows and the ClinVar chip row before 17186 (AFF4B)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults.RecordName {
    /// The record of a reference bundle merge (`ReferenceBundleMergeService+Provenance.swift:116`).
    public static let bundleMerge = "lungfish bundle merge"
    /// The name of that record from dd27eeca8 (2026-05-16) until 6a530fcd9 (2026-10-19).
    public static let referenceMerge = "lungfish reference merge"
}

extension AffectedResults {
    /// The `mergeMode` of a merge that merged the leaves' annotations (`ReferenceBundleMergeService+Provenance.swift:171`),
    /// which 27a70a7c5d (GB1, build 3757) first wrote. Before it a merge dropped the annotations.
    static let mergeModeWithAnnotations = "sequence-and-annotations"

    /// The start of the staging reason a Viral Recon run records when it exported the bundle's annotation database
    /// (`ViralReconAnnotationStaging.swift:84`), which 1415faff4 (build 8490) first wrote.
    static let stagedFromDatabaseReason = "The reference bundle holds no GFF3 file"

    /// Lane AFF4B item 2 (reviews GFF3EXPORT ruling 3, GFF3EXPORT-2 ruling 4, GFF3EXPORT-3 ruling 4, GFF3EXPORT-4 ruling 4).
    /// From 3af455220f (build 4974) the database exporter wrote the phase of each line of a CDS across the origin, or of a plus
    /// CDS written as a descending join, in coordinate order, and iVar's `-g` file (`ViralVariantCallingPipeline.swift:1625`)
    /// and the staged `.gff` of a Viral Recon run (`ViralReconAnnotationStaging.swift:275`, from build 8490) came from it.
    /// From 27a70a7c5d (build 3757) a reference bundle merge built its annotation from the leaf's export and stored a row
    /// that is not a CDS and has several parts as one part. Each row ends at Stable 2026.11.27 (18228). Nothing rewrites
    /// these results on open. A second merge rebuilds the parts of a row only from the leaf's GenBank location text
    /// (`AnnotationDatabase+BuildingNamedParts.swift`), so a BED12 or child-less GFF3 row is repaired only by a merge of the
    /// original bundles with a build that holds a92400996. The GenBank sidecar `annotations/<id>.gff3` is no row: no LGE
    /// reader of it was found (GFF3EXPORT-2 ruling 4 row 2), and the bundle build record does not say a CDS crossed the origin.
    static let gff3ExportRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN",
            kinds: [.variantCallsWithCodonMerging, .viralReconAnnotationFromDatabase], firstBuild: 4974, lastBuild: 18228,
            sentence: "If the reference held a CDS that spans the origin of a circular sequence, or a plus-strand CDS whose "
                + "parts are listed from last to first, the version that made this result wrote that CDS with the wrong frame "
                + "in the annotation file it gave iVar, so the codon and amino acid columns of a variant in that CDS can be wrong.",
            whatToDo: "Run it again with this version, and read an X in a codon that spans the origin as a codon iVar could "
                + "not join, not as a wrong amino acid.",
            fixCommit: "70bb27822"
        ),
        AffectedResultRow(
            backlogID: "GFF3-EXPORT-NON-CDS-ACROSS-ORIGIN-ONE-LINE",
            kinds: [.referenceBundleMergeWithAnnotations], firstBuild: 3757, lastBuild: 18228,
            sentence: "If a bundle merged here held a gene, mRNA, exon or other feature that is not a CDS and spans the origin "
                + "of a circular sequence, the version that merged it stored that feature as one part over the whole sequence, "
                + "so it is drawn, listed and extracted as the whole sequence.",
            whatToDo: mergeAgainFromTheLocationText,
            fixCommit: "1ade284e8"
        ),
        AffectedResultRow(
            backlogID: "GFF3-MERGE-SPLICED-MRNA-KEEPS-INTRON",
            kinds: [.referenceBundleMergeWithAnnotations], firstBuild: 3757, lastBuild: 18228,
            sentence: "If a bundle merged here held a gene, mRNA or other feature that is not a CDS and has several parts, such "
                + "as a spliced mRNA from a GenBank file, the version that merged it stored that feature as one part from its "
                + "first base to its last, so it is drawn, listed and extracted with the bases between its parts.",
            whatToDo: mergeAgainFromTheLocationText,
            fixCommit: "d4311e339"
        ),
        AffectedResultRow(
            backlogID: "GFF3-MERGE-MULTIBLOCK-ROW-ONE-PART",
            kinds: [.referenceBundleMergeWithAnnotations], firstBuild: 3757, lastBuild: 18228,
            sentence: "If a bundle merged here held a feature of several blocks from a BED12 file, or from GFF3 lines that share "
                + "one ID with no exon lines, the version that merged it stored that feature as one part from its first base "
                + "to its last, so it is drawn, listed and extracted with the bases between its blocks, or as the whole "
                + "sequence when it spans the origin of a circular sequence.",
            whatToDo: "Merge the original bundles again with this version, since merging this merged bundle again repairs "
                + "nothing, and make again anything you took from the merged bundle.",
            fixCommit: "a92400996"
        ),
    ]

    /// What to do for a merged row that the leaf's GenBank location text can rebuild (GFF3EXPORT-2 SF2, the brief).
    static let mergeAgainFromTheLocationText = "Merge the original bundles again with this version, which repairs the feature "
        + "only when the original bundle still holds the GenBank location text of that feature, and make again anything you "
        + "took from the merged bundle."

    /// Lane AFF4B item 3 (AFF3 review B2). The ClinVar chip matched `value LIKE '%athogenic%'` from 99f5bb60f (build 179)
    /// until e240a0eb5 (build 17186), which kept a pure Conflicting value as pathogenic. The newest published build before
    /// the fix is 2026.11.23 (15288). The chip kind reads a Variants and a Genotypes export.
    static let clinvarChipConflictingRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "VARIANT-CLINVAR-CHIP-COUNTS-CONFLICTING",
            kinds: [.variantTableExportClinvarJoinedValue], firstBuild: nil, lastBuild: 15288,
            sentence: "The version that wrote this table took variants whose ClinVar significance is "
                + "Conflicting_classifications_of_pathogenicity or Conflicting_interpretations_of_pathogenicity as pathogenic, "
                + "so the table may hold variants that ClinVar does not call pathogenic.",
            whatToDo: "Export the table again with this version.",
            fixCommit: "e240a0eb5"
        ),
    ]

    /// Whether `envelope` is the record of a reference bundle merge that merged the leaves' annotations.
    static func mergedTheLeavesAnnotations(_ envelope: ProvenanceEnvelope) -> Bool {
        guard case .string(let mode)? = envelope.options.explicit["mergeMode"] else { return false }
        return mode == mergeModeWithAnnotations
    }

    /// Whether a Viral Recon record's staged annotation was exported from the bundle's annotation database, by its reason or
    /// by a source that is a database file.
    static func stagedTheAnnotationFromTheDatabase(_ envelope: ProvenanceEnvelope) -> Bool {
        guard case .dictionary(let fields)? = envelope.options.explicit[ViralReconAnnotationStaging.provenanceKey] else {
            return false
        }
        if case .string(let reason)? = fields["reason"], reason.hasPrefix(stagedFromDatabaseReason) { return true }
        if case .file(let source)? = fields["source"] { return source.pathExtension.lowercased() == "db" }
        return false
    }
}
