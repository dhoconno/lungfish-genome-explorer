// ProvenanceInspectorViewModel+Affected.swift - The sentence of an affected result, under its record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishKit
import LungfishWorkflow

extension Notification.Name {
    /// Posted after each lookup of the Provenance model. The model is the `object`, and `userInfo` holds the
    /// matched ``AffectedResultRow``s under ``ProvenanceInspectorViewModel/affectedResultsRowsKey``, none when the
    /// record names an unaffected build. The viewer's strip listens (`ViewerViewController+AffectedResultsStrip`).
    static let affectedResultsDidChange = Notification.Name("LungfishAffectedResultsDidChange")
}

extension ProvenanceInspectorViewModel {
    /// The title of the Warnings row that carries the sentence.
    static let affectedResultsWarningTitle = "Affected result"
    static let affectedResultsRowsKey = "affectedResultRows"

    /// The kind of result `item` is, as the rows of ``AffectedResults`` name it, or nil for an item no row speaks about.
    /// A result type of the sidebar names its kind, and a result in the Analyses folder names its tool in its metadata.
    /// A FASTQ bundle, a folder and a track source, which has no sidebar type, take the kind that `envelope`, the record
    /// the lookup decoded, names (``AffectedResults/kind(of:)``). The lookup calls it off the main actor, since it can
    /// read a file.
    nonisolated static func affectedResultKind(
        for item: ProvenanceInspectableItem, envelope: ProvenanceEnvelope? = nil
    ) -> AffectedResultKind? {
        switch item.sidebarType {
        case .taxTriageResult: return .taxTriage
        case .esvirituResult: return .esViritu
        case .classificationResult: return .kraken2
        case .naoMgsResult: return .naoMgs
        case .nvdResult: return .nvd
        case .czIdResult: return .czIdImport
        case .twelveSAmpliconResultBundle:
            // A 12S run always writes a root record, so the record of a metadata import there replaced it (RECORDS-BIO R4).
            return envelope.map(AffectedResults.isTheRecordOfAMetadataImport) == true ? .twelveSRunRecordReplaced : nil
        case .genotypeResultBundle:
            // The reuse of a sample checkpoint (TTL-ONT-CHECKPOINT-REUSE, CKPT-DEPTH-BIO SF1) and the two sample-bundle genotype
            // rows (FLD-CHIMERA-HIGH-ERROR-ONE-READ-CALL, FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE) are read here, so no other
            // record shows a row it did not show. A record the app's import wrote over the run's keeps no route, so it shows
            // the copies of the two sample-bundle rows, whose words say so (lane AFF4F, review AFF4E F1).
            if let envelope, AffectedResults.isAGenotypeRunRecordAnImportReplaced(envelope) { return .genotypeRunRecordReplaced }
            let kind = envelope.flatMap(AffectedResults.kind(of:))
            return kind == .genotypeCheckpointReuse || kind == .ontSampleBundleGenotype || kind == .genotypeAutoModeShortReadRoute
                ? kind : nil
        case .analysisResult:
            // A result in the Analyses folder names its tool in its metadata. A mapping is a kind only when its record
            // names two loose files bound as a pair (``AffectedResults/kind(of:)``).
            guard let url = item.url, let tool = AnalysesFolder.readAnalysisMetadata(from: url)?.tool else { return nil }
            if mappingTools.contains(tool.lowercased()) {
                return envelope.flatMap(AffectedResults.kind(of:)) == .mappingLoosePair ? .mappingLoosePair : nil
            }
            return affectedResultKind(forTool: tool)
        case .fastqBundle, .folder, nil:
            // A demultiplexed sample reads its run folder's record, and a track source the record of its track: a variant
            // track its call's record, and an alignment track the record beside its BAM, such as a primer trim's.
            return envelope.flatMap(AffectedResults.kind(of:))
        case .sequence:
            // A loose file, such as the FASTQ of `lungfish extract reads -o`, reads only the extraction kind of its sidecar
            // record, so no other record shows a row on a loose file it did not show (EXTRACT-LOOSE-FASTQ-NO-AFFECTED-SENTENCE).
            // A GenBank file `lungfish convert` or the app's export wrote reads its kind too (GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN,
            // and GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE for a bundle's export).
            // A file whose extraction record took a feature across the origin of a circular source reads that narrower kind
            // alone, so it shows that row and not the rows of a bundle (CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX, R-BIO Q-B4 item 8).
            let kind = envelope.flatMap(AffectedResults.kind(of:))
            if kind == .sequenceExtractionBundle, envelope.map(AffectedResults.tookAFeatureAcrossTheOrigin) == true {
                return .sequenceExtractionFeatureAcrossOrigin
            }
            if kind == .kraken2AppReadExtraction, envelope?.workflowName == AffectedResults.RecordName.appClassifierReadExtraction {
                return kind
            }
            return kind == .taxTriageReadExtraction || kind == .genBankExportCircularRecord || kind == .genBankExportGFF3Partial
                ? kind : nil
        case .document:
            // A loose table, such as the TSV of `bundle export-annotation-table`, reads only the kind of a Variants or
            // Genotypes export under misread bar text (VARIANT-BAR-NEGATED-FILTER-TYPE), under a ClinVar rule
            // (VARIANT-CLINVAR-CLNDN-MATCH), under only the High impact chip (VARIANT-CALLED-HIGH-IMPACT-RAW-INFO) or from
            // variant tracks of 25 GB or more (VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR), or of an Annotations export
            // under a dropped rule, conflicting type filters or a potentially expanded related selection.
            let kind = envelope.flatMap(AffectedResults.kind(of:))
            return kind == .variantTableExportNegatedRule || kind == .variantTableExportClinvarDiseaseName
                || kind == .variantTableExportRawInfoHighImpact || kind == .variantTableExportLargeSetFilterDropped
                || kind == .annotationTableExportDroppedRule || kind == .annotationTableExportTypeConflict
                || kind == .annotationRelatedSelection ? kind : nil
        case .unknown:
            // The sidebar previews JSON as unknown. Admit only this recorded JSON export.
            guard item.url?.pathExtension.lowercased() == "json", let envelope,
                  case .string("json")? = envelope.options.explicit["outputFormat"],
                  AffectedResults.exportedWithConflictingAnnotationTypes(envelope)
                    || AffectedResults.mayIncludeUnrelatedAnnotations(envelope) else { return nil }
            return AffectedResults.kind(of: envelope)
        case .registeredBundle:
            // A kind registered by data has no sidebar type of its own (`SidebarItem.swift:69-72`), so its record names the kind.
            // Only the adopt of an RNA-seq plan's counts and an RNA-seq import of one count table are read here, so no other
            // registered kind shows a row it did not show.
            let kind = envelope.flatMap(AffectedResults.kind(of:))
            return kind == .rnaSeqPlanRun || kind == .rnaSeqCountTableImport ? kind : nil
        case .referenceBundle:
            // A region bundle an extraction wrote, a bundle whose own record is the import of a GFF3 or GTF track, a bundle
            // a Geneious import decoded and a bundle a GenBank download built with its NCBI GFF3 track name their kind in that
            // record. No other reference bundle shows a row it did not show before. Variant and alignment tracks are Inspector sources, an annotation track is not, so the record of an
            // annotation import is read on the bundle.
            // Any other bundle with a record names the kind of a BED track an older build kept as one line, when it holds
            // one (ANNOTATION-BED-CRLF-ONE-LINE), which reads the manifest and the track's database read only, or else that
            // of a variant count above its database's rows (VARIANTS-DELETE-STALE-COUNT), read the same way, as
            // under the record a 2026.11.23 `lungfish-cli variants delete` wrote, or else that of the app's sample metadata
            // import (VARIANT-METADATA-IMPORT-COMMIT-IGNORED). The rows add the others.
            let kind = envelope.flatMap(AffectedResults.kind(of:))
            if kind == .sequenceExtractionBundle || kind == .annotationTrackImport || kind == .geneiousReferenceImport
                || kind == .annotationBEDBundleBuild || kind == .genBankDownloadGFF3Track
                || kind == .referenceBundleMergeWithAnnotations { return kind }
            guard let envelope else { return nil }
            if let url = item.url, AffectedResults.attachedABEDTrackStoredAsOneLine(url) { return .annotationBEDTrackOneLine }
            if let url = item.url, AffectedResults.heldAStaleVariantCount(url) { return .variantDeletionStaleCount }
            // A `bundle create` of a gzipped VCF whose track stores 0 over its rows (VCF-GZ-BUNDLE-CREATE-ZERO-COUNT).
            if let url = item.url, AffectedResults.storedZeroForAGzippedVCF(envelope, bundle: url) { return .bundleCreateGzipVariantZeroCount }
            return AffectedResults.madeTheAppsSampleMetadataImportAtAnAffectedBuild(envelope) ? .variantSampleMetadataImport : nil
        case .primerSchemeBundle:
            // An imported primer scheme whose recorded primer count a recount of its BED file does not match
            // (PRIMER-IMPORT-CRLF-COUNT). It reads the manifest and `primers.bed` only.
            guard let url = item.url, let envelope else { return nil }
            return AffectedResults.recordedTooFewPrimers(envelope, bundle: url) ? .primerSchemeImportCounts : nil
        default: return nil
        }
    }

    /// The tools of a mapping in the Analyses folder (`AnalysisToolRegistry`).
    nonisolated static let mappingTools: Set<String> = Set(
        [AnalysisToolID.minimap2, .bwaMem2, .bowtie2, .bbmap].map(\.rawValue)
    )

    nonisolated static func affectedResultKind(forTool tool: String) -> AffectedResultKind? {
        let name = tool.lowercased()
        if name.contains("taxtriage") { return .taxTriage }
        if name.contains("esviritu") { return .esViritu }
        if name.contains("kraken") { return .kraken2 }
        if name.contains("naomgs") || name.contains("nao-mgs") { return .naoMgs }
        if name.contains("nvd") { return .nvd }
        if name.contains("viralrecon") { return .viralRecon }
        if ["spades", "megahit", "skesa", "flye", "hifiasm"].contains(where: name.contains) { return .assembly }
        return nil
    }

    /// Puts the sentence and what to do of each affected row under the record, in the Warnings, and tells the
    /// viewer, unless the item is part of the result the viewer shows (``speaksForViewer``). It runs after the lookup
    /// has built the record's rows, with the `kind` that lookup worked out off the main actor
    /// (``LookupOutcome/affectedResultKind``), and it reads the record that lookup found without writing into the
    /// project. Only a demultiplexing record makes it read a file, the run's small kit definition, to tell whether two
    /// outputs could share a name (DEMUX-SHARED-NAME-CASE-FOLD) or an Exact Bare kit holds FLD0018 (EXACT-BARE-FLUIDIGM-TAGS).
    /// A record that names an unaffected build, a build with no number or no record at all adds nothing, and the viewer's
    /// strip goes when the item speaks for the viewer.
    /// `found` holds the rows the lookup worked out with the files beside the record (``AffectedResults/rows(for:kind:recordFolder:)``).
    func applyAffectedResults(kind: AffectedResultKind?, rows found: [AffectedResultRow]? = nil) {
        let rows: [AffectedResultRow]
        if let envelope = resolvedEnvelope, let kind {
            rows = found ?? AffectedResults.rows(for: envelope, kind: kind)
        } else {
            // A variant track whose call no row names keeps the rows of the primer trim behind it (``affectedRows(for:envelope:kind:recordFolder:)``).
            rows = resolvedEnvelope == nil ? [] : found ?? []
        }
        let shownBefore = warnings.count
        warnings.removeAll { $0.title == Self.affectedResultsWarningTitle }
        let removedRows = warnings.count != shownBefore
        warnings.append(contentsOf: rows.map {
            ProvenanceWarningRow(title: Self.affectedResultsWarningTitle, message: $0.words)
        })
        // Copy copies every displayed row, so the copy text the lookup built follows the Warnings.
        if removedRows || !rows.isEmpty, resolvedEnvelope != nil {
            copyableText = buildCopyableText()
        }
        if speaksForViewer { postAffectedResults(rows) }
    }

    /// Tells the viewers of this Inspector's window which rows matched, none after a clear. The notice is a window
    /// event, so it carries the scope of the window that shows this Inspector.
    func postAffectedResults(_ rows: [AffectedResultRow]) {
        NotificationCenter.default.post(
            name: .affectedResultsDidChange, object: self,
            userInfo: ScopedEventFilter.scopedUserInfo([Self.affectedResultsRowsKey: rows], scope: windowStateScope)
        )
    }

    /// Whether the viewers of the window with `windowScope` take `notice`, a notice of an affected result. It is a
    /// window event (``ScopedEventFilter``), so only the viewers of the window whose Inspector posted it take it, and
    /// a notice with no scope is dropped.
    static func viewerTakes(_ notice: Notification, inWindowWith windowScope: WindowStateScope?) -> Bool {
        ScopedEventFilter.accept(notice, for: windowScope)
    }
}
