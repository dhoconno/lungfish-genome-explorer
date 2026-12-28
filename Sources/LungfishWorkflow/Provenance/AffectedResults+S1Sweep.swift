// AffectedResults+S1Sweep.swift - The affected rows of the S1 sweep before Preview 2026.11.17
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension AffectedResults.RecordName {
    /// `lungfish build-db taxtriage` (`BuildDbProvenanceTool.workflowName`, `BuildDbCommand+Provenance.swift:32`). It is
    /// the root record of a TaxTriage result folder that holds no record of another workflow, an older run or an import,
    /// and the record of the database beside it.
    public static let buildDbTaxTriage = "lungfish build-db taxtriage"
    /// `lungfish fastq merge` (`FastqCommand+Provenance.swift:241`), counted or not (BIO-MERGE Q3).
    public static let fastqMerge = "lungfish fastq merge"
    /// The record a sample metadata import writes when the result holds none
    /// (`SampleMetadataBundleImportService.swift:65-66`). Up to Preview 2026.11.16 it wrote it over the run's record.
    public static let sampleMetadataImport = "Sample metadata import"
    /// The root of the folder `lungfish extract taxa-collection` writes (`ExtractTaxaCollectionCommand.swift:202,232`).
    public static let extractTaxaCollection = "lungfish extract taxa-collection"
    /// The record of a full-length ONT MHC genotyping run (`FullLengthONTMHCGenotypingPipeline+Provenance.swift:227`).
    public static let fullLengthONTMHCGenotype = "lungfish fastq full-length-ont-mhc-genotype"
    /// The root record the old serial runner wrote in a TaxTriage batch, which no route has written since 2.12 K1
    /// (`BuildDbTaxTriageCleanupFreezeTests.swift:240-260`).
    public static let taxTriageSerialBatch = "TaxTriage Serial Batch"
}

extension AffectedResults {
    /// The flag with which `lungfish build-db taxtriage` skips its own cleanup (`BuildDbCommand+TaxTriageCore.swift:60`).
    static let buildDbNoCleanupFlag = "--no-cleanup"

    /// The rows of the S1 sweep before Preview 2026.11.17 that lanes TT-m1, TT-m2, COUNTS and BLAST (AFFECTED-S1 m1) and
    /// DEMUX, QUALITY, MERGE-UNCOUNTED, RECORDS and CKPT-DEPTH (m2) fixed. Preview 2026.11.16 (14223) lacks each fix, so
    /// each row ends there. No source lane names the commit that brought a defect in, so none has a first build. Each
    /// `fixCommit` is the last commit on main that changes code in the row's lane.
    static let s1SweepRows: [AffectedResultRow] = [
        // TT-m1 (4a0597253) keeps `top/`, and the app's recount passes --no-cleanup. Every earlier rebuild of a folder with
        // no record of `taxtriage run` ran the command's own cleanup and deleted `top/`, and so did each recount the app
        // ran on display from 3.2 TTREADS through Preview 2026.11.16. The cleanup of an executor result always kept
        // `top/`, so the row names only the narrower kind (TT-m1, Affected facts).
        AffectedResultRow(
            backlogID: "TT-LEGACY-CLEANUP-REMOVES-TOP", kinds: [.taxTriageLegacyCleanup], firstBuild: nil,
            lastBuild: 14223,
            sentence: "When an earlier version of Lungfish opened or rebuilt this result, it deleted the folder named top "
                + "inside it, so a sample whose rows came only from that folder cannot be counted again.",
            whatToDo: "Import the original TaxTriage run folder again, if you still have it.",
            fixCommit: "7e76f495e"
        ),
        // TT-m2 (2ddb5c113) counts a row on every strain it sums. Its BIO review B1 (20b45dbad) moves the read-count mark
        // to `odr_reads_aligned+organism_references+strain_groups`, so a database with any other `read_count` was built
        // before the fix, and the app counts such a database again once when it shows the result in a project it can
        // write. It does so only while the result's report files exist (`TaxTriageDatabase.isStale`), so a result whose
        // reports are gone keeps the one-strain counts. The recount rewrites the root record only of a folder whose root
        // is the build-db record, so an executor result drops the row on the database's `strain_groups` mark instead (X5-3).
        AffectedResultRow(
            backlogID: "TT-STRAIN-GROUP", kinds: [.taxTriage], firstBuild: nil, lastBuild: 14223,
            sentence: "For a TaxTriage row that sums several strains, the version that made this result used one "
                + "strain's references only for Unique Reads, Extract Reads and BLAST Verify.",
            whatToDo: "Open the result once in a project you can edit or run lungfish-cli build-db taxtriage "
                + "<result folder> --force, either of which counts it again only while its report files are still "
                + "in the result folder, and if those files are gone, run TaxTriage again.",
            fixCommit: "393d2bf2f"
        ),
        // COUNTS (8183187a1) keys each mate on its whole pair. The import writes Unique Reads into the result's NAO-MGS
        // database, so an earlier import keeps the low count until its results file is imported again. The import's
        // record names the build that wrote it, as for NAOMGS-UNALIGNED-MATE-HIT (``AffectedResults/builds(of:)``).
        AffectedResultRow(
            backlogID: "NAOMGS-DEDUP-READ-COUNT", kinds: [.naoMgs], firstBuild: nil, lastBuild: 14223,
            sentence: "The version that imported this result counted a NAO-MGS read as a PCR duplicate when it shared its "
                + "place, strand and length with a read of a different pair, so Unique Reads can read low and PCR "
                + "duplicates can read high.",
            whatToDo: "Import the original results file again, which makes a second result beside this one, then "
                + "remove this result.",
            fixCommit: "ca94c5f41"
        ),
        // BIO-BLAST ruling D. A verdict is saved in blast-result.json and never judged again on open, and a row takes no
        // test of each result, so the row holds kinds and builds, with Kraken 2 since BLAST-FIX m1 (b4de7f438). By
        // UX-BLAST-NOTAX item 11 it adds no kind. A result saved before `judgedAt` and a Kraken 2 result judged on its
        // report's tree alone stay in it, and a result judged at `rowTaxId` or `names` reads Not judged on reopen.
        AffectedResultRow(
            backlogID: "BLAST-NAME-PHRASE-LEAK", kinds: [.naoMgs, .esViritu, .taxTriage, .nvd, .kraken2],
            firstBuild: nil, lastBuild: 14223,
            sentence: "A Verify with BLAST… badge that an earlier version saved on this result could count a read as "
                + "supporting when its best match was a record of another species whose name holds the row's name, "
                + "such as Woolly monkey hepatitis B virus on a Hepatitis B virus row.",
            whatToDo: "With NCBI Taxonomy installed, run Verify with BLAST… again on any row that read Supported or Mixed.",
            fixCommit: "973125c78"
        ),
        // Lane AFFECTED-S1 m2, from here on. DEMUX (8f60dd82c to 3a78e2507) carries the Demux tab's Min Overlap and Allow
        // indels to the run and refuses a cell that holds another barcode's sequence. Before it, a run the tab started
        // searched each kit barcode's own sequence with the default overlap and indels, and the record cannot tell which
        // rows showed a typed sequence (DEMUX, Affected facts K5), so the row holds every run a plan started.
        AffectedResultRow(
            backlogID: "DEMUXPLAN-LIMITS-S3-GROUP", kinds: [.fastqDemultiplexPlanRun], firstBuild: nil, lastBuild: 14223,
            sentence: "This run used the kit's barcode sequences and the default Min Overlap and Allow Indels, "
                + "whatever the Demux tab showed.",
            whatToDo: "If you changed any of them, demultiplex again from the tab.",
            fixCommit: "3a78e2507"
        ),
        // QUALITY (f61cae192, 38b4b5ebe) stores the statistics of the file a FASTQ operation stored. Neither the manifest
        // nor the record says which were stored, and of the operations only a trim names a kind, so the row holds every
        // trim and says "if the reads held scores of 0 or 1" (BIO-QUALITY Q4, QUALITY-BIO check 6 and SF3).
        AffectedResultRow(
            backlogID: "DERIVED-STATS-PRESTORAGE", kinds: [.fastqTrim], firstBuild: nil, lastBuild: 14223,
            sentence: "Mean Q and the quality charts describe the reads before Lungfish stored them, which raised every "
                + "score of 0 or 1 to 2, so if the reads held scores of 0 or 1, those figures can read a little lower than the "
                + "stored reads, while Q20 and Q30 are not changed.",
            whatToDo: "Run the operation again to measure the stored reads.",
            fixCommit: "f61cae192"
        ),
        // MERGE-UNCOUNTED (be15a4fdc) stops the app's merge from passing --count-duplicates. Every app merge before it
        // recorded the counted step (BIO-MERGE Q3, whose words these are, cut to one sentence of at most 35 words by
        // STRIP-WORDS-LENGTH).
        AffectedResultRow(
            backlogID: "MERGE-COUNTED-INVENTED-Q", kinds: [.fastqCountedMerge], firstBuild: nil, lastBuild: 14223,
            sentence: "The version that made these reads wrote a quality score of 40 on every base, kept one copy of "
                + "each read sequence, which later steps count once, and dropped the mate pairing of unmerged reads.",
            whatToDo: "Merge the original read pairs again with this version, and redo any trimming, filtering, assembly, "
                + "mapping or variant calling that used these merged reads.",
            fixCommit: "be15a4fdc"
        ),
        // RECORDS (d9939b95f) adds a metadata import to the record that stands in the bundle. Before it the import wrote
        // its own record over the run's. A 12S run always writes a root record, so on a 12S result the import's record
        // always means the run's is gone (RECORDS-BIO R4). The kind comes from the sidebar type and the record's root.
        AffectedResultRow(
            backlogID: "TWELVES-IMPORT-REPLACES-RUN-RECORD", kinds: [.twelveSRunRecordReplaced], firstBuild: nil,
            lastBuild: 14223,
            sentence: "A sample metadata import replaced this bundle's record of its 12S run, so its command, times and "
                + "tool versions are gone.",
            whatToDo: "Run the 12S matching again for a full record.",
            fixCommit: "cc18a4e12"
        ),
        // The same fix for the other results the import takes whose run or import writes a root record in the result
        // folder: EsViritu (RECORDS-BIO R4), the runs the executor records and NAO-MGS imports
        // (``kindsWhoseRunRecordAnImportReplaced``). The run's build went with its record, so no older row can be judged
        // by it, and the words say so (IMPORT-BUILD-HIDES-OLDER-ROWS, BIO-a). They say may have, since the folder cannot
        // show whether a run record was there before the import's (RECORDS-OTHER-TYPES-FIRST-RECORD).
        AffectedResultRow(
            backlogID: "RECORDS-AFFECTED-OTHER-RESULT-TYPES", kinds: [.resultRunRecordReplaced], firstBuild: nil,
            lastBuild: 14223,
            sentence: "A sample metadata import may have replaced the run's record of this result, so Lungfish cannot tell "
                + "which faults of older versions touched it.",
            whatToDo: "To get a full record, run the analysis again with this version, or import the original results "
                + "again for a NAO-MGS or NVD result.",
            fixCommit: "cc18a4e12"
        ),
        // RECORDS (2e44adecd) adds the steps of an input's own record to an in-place ingest. Before it, an ingest that
        // removed the original also removed the extraction record beside it, and the folder's record cannot show whether
        // the file had one, so the words say "may have dropped" (RECORDS-BIO R4).
        AffectedResultRow(
            backlogID: "PAIRING-RECORD-LOST", kinds: [.fastqIngestDroppedExtractionRecord], firstBuild: nil,
            lastBuild: 14223,
            sentence: "Lungfish's ingestion of this file, which replaced the original file, may have dropped the record of the "
                + "extraction it came from, which held the source file, its digest and the per-taxon counts.",
            whatToDo: "Extract the reads again if you need that record.",
            fixCommit: "cc18a4e12"
        ),
        // CKPT-DEPTH (0019e8379) reuses a sample checkpoint only when each output is the file it recorded. Before it a
        // reuse checked only that each output existed (CKPT-DEPTH-BIO SF1, whose words these are).
        AffectedResultRow(
            backlogID: "TTL-ONT-CHECKPOINT-REUSE", kinds: [.genotypeCheckpointReuse], firstBuild: nil, lastBuild: 14223,
            sentence: "A sample reused from saved results could hold files that a later run with other settings, stopped "
                + "part way, had overwritten, so its calls may not match this run's settings.",
            whatToDo: "Run the genotyping again without reusing earlier results.",
            fixCommit: "0019e8379"
        ),
    ]

    /// Whether `envelope`, a record of `lungfish build-db taxtriage`, ran the command's own cleanup, which deleted `top/`
    /// until TT-m1. That is a completed run with `--no-cleanup` in neither its argv, a step's argv nor its options. An
    /// executor result's root record names `taxtriage run`, whose cleanup kept `top/`, so it is never such a record.
    static func ranTheLegacyTaxTriageCleanup(_ envelope: ProvenanceEnvelope) -> Bool {
        guard envelope.status == .completed else { return false }
        if case .boolean(true)? = envelope.options.explicit["noCleanup"] { return false }
        return !([envelope.argv] + envelope.steps.map(\.argv)).contains { $0.contains(buildDbNoCleanupFlag) }
    }
}

// MARK: - The rows a record shows, with its narrower kinds

extension AffectedResults {
    /// The rows for `kind` that hold every build that may have made the result `envelope` records (``builds(of:)``), with
    /// the rows of each narrower kind the record names beside `kind` (``narrowerKinds(of:beside:)``), in table order. A build
    /// holds a row as ``AffectedResultRow/mayHold(build:)`` says, which includes a candidate packaged before the row's fix.
    public static func rows(for envelope: ProvenanceEnvelope, kind: AffectedResultKind) -> [AffectedResultRow] {
        rows(for: envelope, kind: kind, narrowerIn: nil)
    }

    /// The rows of ``rows(for:kind:)``, whose narrower kinds read the definition as the copy beside the record in `folder`,
    /// the folder that holds the record now, when its path is gone (AFFECTED-NARROWER-DEMUX-KIND-BY-ABSOLUTE-PATH). Its
    /// label differs from `recordFolder:`, since an optional overload of ``rows(for:kind:)`` would call itself.
    private static func rows(
        for envelope: ProvenanceEnvelope, kind: AffectedResultKind, narrowerIn folder: URL?
    ) -> [AffectedResultRow] {
        let recordBuilds = kind == .kraken2AppReadExtraction ? kraken2ExtractionBuilds(of: envelope) : builds(of: envelope)
        // The row of the legacy cleanup holds the build of the run that ran it, which a rebuild's record carries
        // (``legacyCleanupRun(in:)``), so a recount keeps the row (TT-LEGACY-CLEANUP-ROW-VANISHES-ON-RECOUNT).
        let cleanupBuilds = legacyCleanupRun(in: envelope).map { builds(of: $0) } ?? recordBuilds
        let kinds = narrowerKinds(of: envelope, beside: kind, recordFolder: folder).union([kind])
        let matched = rows.filter {
            guard let builds = $0.kinds == [.taxTriageLegacyCleanup] ? cleanupBuilds : recordBuilds else { return false }
            return !kinds.isDisjoint(with: $0.kinds) && $0.mayHold(build: builds.lowerBound)
                && $0.mayHold(build: builds.upperBound) && !isRuledOut($0, by: envelope)
        }
        // The saved Results span is inside the chart span. Its sentence covers both routes.
        if kind == .kraken2AppReadExtraction, matched.contains(where: { $0.backlogID == savedResultsExtractionID }) {
            return matched.filter { $0.backlogID != chartExtractionID }
        }
        return matched
    }

    /// The id of the row of a single-end Viral Recon run (VIRALRECON-SE-ADAPTER-ROW-ON-PAIRED-RESULTS).
    static let singleEndAdapterRowID = "VIRALRECON-SE-ADAPTER-GUESS"

    /// The id of the row of the placeholder ID of a GFF3 line (AFFECTED-GFF3-ID-DOT-ROW-ON-GTF).
    static let placeholderIDRowID = "MULTIPART-PLACEHOLDER-ID-MERGES-SEPARATE-FEATURES"
    /// The ids of the two rows whose words speak of separate R1 and R2 files (AFFECTED-RNASEQ-KIND-ALL-ADOPTS).
    static let loosePairRowIDs: Set<String> = ["LOOSE-PAIR-SHORT-MATE", "LOOSE-PAIR-OUT-OF-STEP"]

    /// Whether `envelope` shows that `row` does not apply to its result, so the row stays off it. The placeholder ID row speaks
    /// of a GFF3 file, so a track whose record names no GFF3 file keeps none (``importedAGFF3File(_:)``), and the loose-pair
    /// rows speak of R1 and R2 files, so an RNA-seq adopt of single reads keeps neither. VIRALRECON-SE-ADAPTER-GUESS
    /// begins "A single-end Viral Recon run", and a record whose `readPairing` lists samples, none of which ran single-end, was
    /// paired only (`ViralReconReadPairingDecision.provenanceValue`, its `handling` key). A record with no such list, as the
    /// oldest builds wrote, or with a sample entry that cannot be read keeps the row, whose words say "If this run used single-end reads".
    static func isRuledOut(_ row: AffectedResultRow, by envelope: ProvenanceEnvelope) -> Bool {
        if row.backlogID == placeholderIDRowID { return !importedAGFF3File(envelope) }
        // An RNA-seq adopt whose plan read single reads only held no mates (``adoptedSingleReadsOnly(_:)``).
        if loosePairRowIDs.contains(row.backlogID),
           envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) == RecordName.rnaSeqAdopt {
            return adoptedSingleReadsOnly(envelope)
        }
        // The two rows of the command's primer BED say iVar cut or trimmed reads (L6 fix review BIO SF3), and the lone-CR
        // one holds only a record whose primer BED has a lone CR, not a wizard copy with CRLF ends or gone (SF2).
        if row.backlogID == "PRIMER-BED-NO-STRAND-CLI" { return !mayHaveRunIVarTrim(envelope) }
        if row.backlogID == "VIRALRECON-PRIMER-BED-CR-CLI" {
            return !mayHaveRunIVarTrim(envelope) || !namedAPrimerBEDWithALoneCarriageReturn(envelope)
        }
        guard row.backlogID == singleEndAdapterRowID,
              case .array(let samples)? = envelope.options.explicit["readPairing"], !samples.isEmpty else { return false }
        return !samples.contains { sample in
            guard case .dictionary(let fields) = sample, case .string(let handling)? = fields["handling"] else { return true }
            return handling == FASTQReadLayoutHandling.asSingle.rawValue
        }
    }

    /// iVar's primer trim runs only in the Illumina amplicon branch, and not when a skip option turns it off
    /// (`workflows/viralrecon.nf:387`). A record that names none of these options may have run it.
    static func mayHaveRunIVarTrim(_ envelope: ProvenanceEnvelope) -> Bool {
        func value(_ key: String) -> String? {
            if case .string(let text)? = envelope.options.explicit[key] { return text }
            return nil
        }
        return value("platform") != "nanopore" && value("skip_ivar_trim") != "true" && value("skip_variants") != "true"
    }

    /// The results whose run or import writes its root record in the folder a sample metadata import writes into
    /// (`ResultBundleSampleMetadataResolver.swift:7-36`): EsViritu (`EsVirituPipeline.swift:652,686`, RECORDS-BIO R4),
    /// TaxTriage, Kraken 2 and EsViritu runs (`AnalysisRunExecutor`, step P4) and NAO-MGS imports
    /// (`MetagenomicsImportService.swift:1206`). A genotyping run writes `full-length-ont-mhc-genotyping-provenance.json`,
    /// which the import never wrote over, so it is not here. The resolver's fallback (`ResultBundleSampleMetadataResolver.swift:38`)
    /// reaches no NVD folder, whose `hits.sqlite` it opens as NAO-MGS's, but the Inspector's import reaches an NVD import's
    /// folder (`MainSplitViewController+ClassifierDisplay.swift:1147-1154`), so NVD is here. A CZ ID folder holds no sample
    /// folder and its viewer offers no import, so no route reached it (RECORDS-IMPORT-FALLBACK-TYPES).
    static let kindsWhoseRunRecordAnImportReplaced: Set<AffectedResultKind> = [.taxTriage, .esViritu, .kraken2, .naoMgs, .nvd]

    /// The narrower kinds `envelope` names beside the kind of its result, whose rows that result shows too, since one record
    /// names one kind (``kind(of:)``): a TaxTriage result the legacy cleanup rebuilt, a result whose run record a metadata
    /// import replaced, a demultiplexing run a plan started, a demultiplexing run whose kit could give two samples one output
    /// (``demuxOutputNamesCouldClash(_:)``, which reads a file), an Exact Bare run whose kit holds FLD0018
    /// (``searchedFluidigmTagsWithExactBare(_:)``, which reads it too), an in-place ingest that dropped an extraction record,
    /// an extraction whose strand the old build got wrong, iVar calls with codon merging off or on, a run the check of placed
    /// reads reached in a case it got wrong, and a definition that holds the IDT UD table's pairs (both read the definition).
    /// The four tests that read the definition read it with `recordFolder` (``recordedCustomKit(_:recordFolder:)``). An
    /// `RNA-seq export` folder names the kinds of its scripts' faults (``narrowerKindsOfAnRNASeqExport(_:recordFolder:)``),
    /// most of which read `samples.tsv` and `counts.tsv` in `recordFolder`, so a call with no folder names only ComBat-seq.
    static func narrowerKinds(
        of envelope: ProvenanceEnvelope, beside kind: AffectedResultKind, recordFolder: URL? = nil
    ) -> Set<AffectedResultKind> {
        let root = envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines)
        var kinds: Set<AffectedResultKind> = []
        if kind == .taxTriage, root == RecordName.buildDbTaxTriage, legacyCleanupRun(in: envelope) != nil {
            kinds.insert(.taxTriageLegacyCleanup)
        }
        if kindsWhoseRunRecordAnImportReplaced.contains(kind), isTheRecordOfAMetadataImport(envelope) {
            kinds.insert(.resultRunRecordReplaced)
        }
        if kindsWhoseRunRecordAnImportReplaced.contains(kind) || kind == .twelveSRunRecordReplaced,
           isTheRecordOfACLIMetadataImport(envelope) {
            kinds.insert(.cliMetadataImportReplacedRunRecord)
        }
        if root == RecordName.fastqDemultiplex, aDemuxPlanStartedTheRun(envelope) { kinds.insert(.fastqDemultiplexPlanRun) }
        if root == RecordName.fastqDemultiplex, demuxOutputNamesCouldClash(envelope, recordFolder: recordFolder) {
            kinds.insert(.fastqDemultiplexOutputNamesCouldClash)
        }
        if root == RecordName.fastqDemultiplex, searchedFluidigmTagsWithExactBare(envelope, recordFolder: recordFolder) {
            kinds.insert(.fastqDemultiplexExactBareFluidigm)
        }
        if root == RecordName.extractTaxaCollection, anInPlaceIngestDroppedTheExtractionRecord(envelope) {
            kinds.insert(.fastqIngestDroppedExtractionRecord)
        }
        // The narrower kinds of the annotation S1 fixes (``annotationRouteRows``).
        if kind == .sequenceExtractionBundle, tookAStrandTheOldBuildGotWrong(envelope) {
            kinds.insert(.sequenceExtractionStrandOrder)
        }
        if kind == .variantCalls, ranIVarWithoutAnAnnotationFile(envelope) { kinds.insert(.variantCallsWithoutCodonMerging) }
        if kind == .variantCalls, ranIVarWithAnAnnotationFile(envelope) { kinds.insert(.variantCallsWithCodonMerging) }
        // The narrower kinds of lane AFF3 (``sweep20261128Rows``).
        if root == RecordName.fastqDemultiplex, reachedAFaultOfTheCheckOfPlacedReads(envelope, recordFolder: recordFolder) {
            kinds.insert(.fastqDemultiplexPlacedReadsCheck)
        }
        if root == RecordName.fastqDemultiplex, heldTheIDTUDTablePairs(envelope, recordFolder: recordFolder) {
            kinds.insert(.fastqDemultiplexIDTTablePairs)
        }
        // The narrower kinds of lane AFF4 (``sweep20261128Rows``).
        if root == RecordName.rnaSeqExport {
            kinds.formUnion(narrowerKindsOfAnRNASeqExport(envelope, recordFolder: recordFolder))
        }
        // Lanes AFF5 and AFF9: a reference bundle names the kinds of a BED track kept as one line, of a variant count a CLI
        // delete kept and of the app's sample metadata import beside the kind its record names, or the one of them the
        // Inspector names (``referenceBundleKinds``).
        if referenceBundleKinds.contains(kind) {
            if let recordFolder, attachedABEDTrackStoredAsOneLine(recordFolder) { kinds.insert(.annotationBEDTrackOneLine) }
            if let recordFolder, heldAStaleVariantCount(recordFolder) { kinds.insert(.variantDeletionStaleCount) }
            if let recordFolder, storedZeroForAGzippedVCF(envelope, bundle: recordFolder) {
                kinds.insert(.bundleCreateGzipVariantZeroCount)
            }
            if madeTheAppsSampleMetadataImportAtAnAffectedBuild(envelope) { kinds.insert(.variantSampleMetadataImport) }
        }
        // Lane AFF6: a Viral Recon run whose staged primer BED holds a carriage return or is gone.
        if kind == .viralRecon, stagedAPrimerBEDWithACarriageReturn(envelope) { kinds.insert(.viralReconPrimerBEDWithCR) }
        // Lane BEDS: a Viral Recon run whose staged primer BED has a primer line with no strand.
        if kind == .viralRecon, stagedAStrandlessPrimerBED(envelope) { kinds.insert(.viralReconStrandlessPrimerBED) }
        // Lane AFF4B: a Viral Recon run whose staged annotation was exported from the bundle's database.
        if kind == .viralRecon, stagedTheAnnotationFromTheDatabase(envelope) { kinds.insert(.viralReconAnnotationFromDatabase) }
        // Lane C-AFFTRACK: a strandless trim whose scheme's BED file iVar also read as one primer.
        if kind == .bamPrimerTrimStrandlessScheme, trimmedWithACarriageReturnBED(envelope) {
            kinds.insert(.bamPrimerTrimPrimerBEDWithCR)
        }
        // Lane F12: a strandless or carriage-return trim whose scheme or BAM covered more than one sequence.
        if kind == .bamPrimerTrimStrandlessScheme || kind == .bamPrimerTrimPrimerBEDWithCR, trimmedOverSeveralSequences(envelope) {
            kinds.insert(.bamPrimerTrimSeveralSequences)
        }
        // Lane AFF7: a flank taken on a feature of several parts.
        if kind == .sequenceExtractionBundle, tookAFlankOnAFeatureOfSeveralParts(envelope) {
            kinds.insert(.sequenceExtractionMixedStrandFlanks)
        }
        if kind == .sequenceExtractionBundle, tookAFlankOnAFeatureWhosePartsGoBack(envelope) {
            kinds.insert(.sequenceExtractionOutOfOrderFlanks)
        }
        if kind == .sequenceExtractionBundle, madeANewBundleOfAFeatureOfSeveralParts(envelope) {
            kinds.insert(.sequenceExtractionNewBundleParts)
        }
        // Lane C-TOPO-AFF: a feature across the origin of a circular source, read as the box (reads the source's manifest).
        if kind == .sequenceExtractionBundle, tookAFeatureAcrossTheOrigin(envelope) {
            kinds.insert(.sequenceExtractionFeatureAcrossOrigin)
        }
        // Lane AFF2: a variant track named otherwise whose calls the viewer shows in the region and the old rule left out
        // (reads the source's manifest and its variant databases).
        if kind == .sequenceExtractionBundle, leftOutCallsTheViewerShows(envelope) {
            kinds.insert(.sequenceExtractionVariantChromosomeAlias)
        }
        if root == RecordName.fastqDemultiplex, aPlanRowsSecondIndexIsAnotherRowsFirst(envelope, recordFolder: recordFolder) {
            kinds.insert(.fastqDemultiplexPlanStaleThreePrimeCell)
        }
        if root == RecordName.fastqDemultiplex, searchedAnONTKitAtTheOverlapOf3(envelope, recordFolder: recordFolder) {
            kinds.insert(.fastqDemultiplexONTOverlapThree)
        }
        if root == RecordName.fastqDemultiplex, searchedAPacBioKitAtTheOverlapOf3(envelope, recordFolder: recordFolder) {
            kinds.insert(.fastqDemultiplexPacBioOverlapThree)
        }
        if root == RecordName.fastqDemultiplex, searchedAPacBioSingleEndKitAnywhere(envelope, recordFolder: recordFolder) {
            kinds.insert(.fastqDemultiplexPacBioSingleEndAnywhere)
        }
        // A type= rule can also name the old dropped-rule kind, even on a later build.
        if kind == .annotationTableExportDroppedRule, exportedWithConflictingAnnotationTypes(envelope) {
            kinds.insert(.annotationTableExportTypeConflict)
        }
        if kind == .annotationTableExportDroppedRule || kind == .annotationTableExportTypeConflict,
           mayIncludeUnrelatedAnnotations(envelope) {
            kinds.insert(.annotationRelatedSelection)
        }
        // One record names one kind, so a Variants export under misread bar text and a ClinVar rule shows both rows.
        if kind == .variantTableExportNegatedRule, exportedVariantsUnderAClinvarRule(envelope) {
            kinds.insert(.variantTableExportClinvarDiseaseName)
        }
        // Lane AFF3 (bio-s1-2026-12-11): the Variants filter kinds beside any kind of a Variants export.
        if variantTableExportKinds.contains(kind) { kinds.formUnion(variantFilterExportKinds(envelope)) }
        return kinds
    }

    /// The kind of a record whose root ``kind(of:)`` does not switch on itself. An in-place ingest merges into the record
    /// that stands in the folder, which keeps its own root name, so the ingest shows only as its step (BIO-ROUTES-5 item 4),
    /// and a pair ingested in place is the loose-pair kind first, even in a taxa collection, which names the narrower
    /// kind of a dropped extraction record beside it.
    static func kindOfAnotherRoot(_ envelope: ProvenanceEnvelope) -> AffectedResultKind? {
        switch envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) {
        case extractContigsRecordName:
            return madeAWholeSequenceBundleUnderAFeaturesName(envelope) ? .contigsBundleNamedLikeASequence : nil
        case RecordName.buildDbTaxTriage:
            return legacyCleanupRun(in: envelope) != nil ? .taxTriageLegacyCleanup : nil
        case RecordName.fastqMerge:
            return envelope.steps.contains { $0.toolName == fastqMergeCountedStep } ? .fastqCountedMerge : nil
        case RecordName.fullLengthONTMHCGenotype:
            return envelope.steps.contains { $0.toolName == genotypeCheckpointReuseStep } ? .genotypeCheckpointReuse : nil
        case RecordName.extractTaxaCollection:
            if mergedIngestOfTwoLooseFiles(envelope) { return .fastqIngestLoosePair }
            return anInPlaceIngestDroppedTheExtractionRecord(envelope) ? .fastqIngestDroppedExtractionRecord : nil
        case RecordName.geneiousImport:
            return decodedFromAGeneiousDocument(envelope) ? .geneiousReferenceImport : nil
        case RecordName.rnaSeqImport:
            return importedACountTable(envelope) ? .rnaSeqCountTableImport : nil
        case RecordName.rnaSeqExport:
            return .rnaSeqExport
        case RecordName.genotypeExportLabKey:
            return .genotypeLabKeyExport
        case RecordName.bamPrimerTrim:
            // A strandless trim names its BED file's carriage return beside it (``narrowerKinds``), any other trim that alone.
            // Either names a trim over several sequences beside it too, and a trim that is neither names that alone (F12).
            if trimmedWithAStrandlessScheme(envelope) { return .bamPrimerTrimStrandlessScheme }
            if trimmedWithACarriageReturnBED(envelope) { return .bamPrimerTrimPrimerBEDWithCR }
            return trimmedOverSeveralSequences(envelope) ? .bamPrimerTrimSeveralSequences : nil
        case RecordName.convert:
            // A GenBank input names the circular kind, a bundle input the kind of a GFF3 partial CDS written as complete.
            if convertedACircularGenBankRecordAsLinear(envelope) { return .genBankExportCircularRecord }
            return convertedAGFF3PartialCDSAsComplete(envelope) ? .genBankExportGFF3Partial : nil
        case RecordName.exportAnnotationTable:
            if exportedVariantsUnderMisreadBarText(envelope) { return .variantTableExportNegatedRule }
            // A Variants export under the ClinVar chip or a ClinVar significance rule (VARIANT-CLINVAR-CLNDN-MATCH). Beside a
            // misread rule it is a narrower kind (``narrowerKinds``).
            if exportedVariantsUnderAClinvarRule(envelope) { return .variantTableExportClinvarDiseaseName }
            if let kind = variantFilterExportKinds(envelope).first { return kind }
            if exportedAnnotationsUnderADroppedRule(envelope) { return .annotationTableExportDroppedRule }
            fallthrough
        case RecordName.legacyAnnotationTableExport:
            if exportedWithConflictingAnnotationTypes(envelope) { return .annotationTableExportTypeConflict }
            return mayIncludeUnrelatedAnnotations(envelope) ? .annotationRelatedSelection : nil
        default:
            if mergedIngestOfTwoLooseFiles(envelope) { return .fastqIngestLoosePair }
            return kindOfASampleSplitOrAlignmentExtraction(envelope)
        }
    }

    /// The build of 1349ff499 (2026-09-29), the first commit whose CLI inside the app took the app's build from the app's
    /// Info.plist. Before it that CLI wrote `Lungfish <version> (dev)` at the root of every record it made, among them the
    /// analyses the app ran through it, and the last release before it is 2026.9.57 (5806) (AFFECTED-OLDEST-RECORDS-UNNAMED).
    static let firstBuildWhoseCLIRecordsTheBuild = 5807

    /// Whether `bracket` is the `dev` of a `Lungfish <version> (dev)` root whose version is a published release older than
    /// ``firstBuildWhoseCLIRecordsTheBuild``, so ``builds(of:)`` reads the root as the bare version (BIO-a). A later `dev`,
    /// a version never published and a version before CalVer name no build, since an unpackaged process records `dev` too.
    static func isTheDevOfAnOlderRelease(_ bracket: String, version: String) -> Bool {
        bracket == "dev"
            && publishedReleases.contains { $0.version == version && $0.build < firstBuildWhoseCLIRecordsTheBuild }
    }

    /// The step every merge the app ran up to Preview 2026.11.16 recorded (`FastqCommand+Provenance.swift:210`).
    static let fastqMergeCountedStep = "lungfish fastq merge count-duplicates"
    /// The step of a sample a genotyping run reused (`FullLengthONTMHCGenotypingPipeline+Checkpoints.swift:443`). Its argv
    /// starts with `lungfish-cli` and names no subcommand the CLI has, so only the tool name marks it (CKPT-DEPTH-BIO SF1).
    static let genotypeCheckpointReuseStep = "lungfish full-length ONT MHC sample checkpoint reuse"

    /// Whether `envelope`, a record of a result, is the record a sample metadata import wrote. On a result whose run writes
    /// a root record, that record was the run's until RECORDS (RECORDS-BIO R4).
    public static func isTheRecordOfAMetadataImport(_ envelope: ProvenanceEnvelope) -> Bool {
        envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) == RecordName.sampleMetadataImport
    }

    /// Whether a `lungfish fastq demultiplex` record names the definition Demultiplex… of the Demux tab writes,
    /// `<dataset> demux plan <12 hex>.csv` (`FASTQDemultiplexPlanLaunch.swift:165`), in `kit` or in `customBarcodeKit`,
    /// the copy of the same name the run kept (`FastqCommand.swift:385-386`, `:450`, DEMUX Affected facts K5).
    static func aDemuxPlanStartedTheRun(_ envelope: ProvenanceEnvelope) -> Bool {
        let options = envelope.options.explicit
        let paths: [String] = ["kit", "customBarcodeKit"].compactMap {
            switch options[$0] {
            case .string(let path)?: return path
            case .file(let url)?: return url.path
            default: return nil
            }
        }
        return paths.contains { path in
            let name = URL(fileURLWithPath: path).lastPathComponent
            guard name.hasSuffix(".csv"), let marker = name.range(of: " demux plan ", options: .backwards),
                  marker.lowerBound > name.startIndex else { return false }
            let digest = name[marker.upperBound...].dropLast(4)
            return digest.count == 12 && digest.allSatisfy { $0.isHexDigit && !$0.isUppercase }
        }
    }

    /// Whether an in-place ingest removed the original of a file whose extraction record it did not carry: an ingest step
    /// (`FastqIngestSubcommand.swift:246`), `deleteOriginals` true (`:199`) and no step of the extraction
    /// (`TaxonomyExtractionPipeline.swift:448`). Without `--delete-originals` the file's own record stayed beside it.
    static func anInPlaceIngestDroppedTheExtractionRecord(_ envelope: ProvenanceEnvelope) -> Bool {
        guard case .boolean(true)? = envelope.options.explicit["deleteOriginals"] else { return false }
        return envelope.steps.contains { $0.toolName == "FASTQIngestionPipeline" }
            && !envelope.steps.contains { $0.toolName == "TaxonomyExtractionPipeline" }
    }
}

// MARK: - The rows a record shows with the files beside it (BIO-a)

extension AffectedResults {
    /// The rows that lead the table. Each of the first four can make a TaxTriage negative control read clean, which undoes
    /// every call of the batch, and BUILDDB-BAM-FIT touches one sample's views and counts (AFFECTED-STRIP-WORDS-AND-WIRING).
    static let leadingRowIDs = [
        "TAXTRIAGE-FAILED-CONTROL-READS-CLEAN", "TAXTRIAGE-CONTROL-PARTIAL-RESULT", "TTREADS", "IMPORT-TAXTRIAGE-BATCH-HIDDEN",
        "BUILDDB-BAM-FIT",
    ]

    /// The table in the order the Inspector's Warnings and the viewer's strip show it, which is table order: the rows of
    /// ``leadingRowIDs`` first, then every other row of ``writtenRows`` in its written order.
    public static let rows: [AffectedResultRow] = leadingRowIDs.compactMap { id in writtenRows.first { $0.backlogID == id } }
        + writtenRows.filter { !leadingRowIDs.contains($0.backlogID) }

    /// The rows ``rows(for:kind:)`` gives, less those the files in `recordFolder`, the folder of the record, show a later
    /// build repaired. It reads files, so the Inspector calls it from its detached lookup. Opening a TaxTriage result in a
    /// project the app can edit builds `taxtriage.sqlite` again and counts it, but never rewrites the record, which names the
    /// build that ran the analysis (AFFECTED-REPAIRED-RESULT-KEEPS-NOTICE). So BUILDDB-BAM-FIT goes once the database holds
    /// the `fitted_bam_samples` mark, and TTREADS once it holds a read-count mark that a build with the TTREADS fix wrote,
    /// each of which starts with `odr_reads_aligned` (``TaxTriageDatabase/currentReadCount``). A database with no mark keeps both.
    /// A batch of the old serial runner adds the rows of its database record's cleanup
    /// (``rowsOfTheLegacyCleanup(underSerialBatch:database:)``), and all keep table order. The rows of ``blastBadgeRowIDs``
    /// go when neither `recordFolder`, a folder directly under it, nor its project holds a `blast-verifications` folder,
    /// where every saved verdict lives, since such a result holds no badge (AFFECTED-BLAST-ROW-NEVER-RAN, ruling
    /// X3-2-decide Q3). It reads no verdict.
    public static func rows(
        for envelope: ProvenanceEnvelope, kind: AffectedResultKind, recordFolder: URL
    ) -> [AffectedResultRow] {
        func holdsVerdicts(_ folder: URL) -> Bool {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(BlastVerificationArchive.directoryName).path)
        }
        // A batch keeps each sample's verdicts in that sample's folder, one level under the record (kraken2SampleResultDirectory).
        let holdsAny = holdsVerdicts(recordFolder)
            || BlastVerificationArchive.savedSearchProject(ofResult: recordFolder).map(holdsVerdicts) == true
            || ((try? FileManager.default.contentsOfDirectory(at: recordFolder, includingPropertiesForKeys: nil)) ?? [])
                .contains(where: holdsVerdicts)
        let hidden: Set<String> = holdsAny ? [] : blastBadgeRowIDs
        let shown = rows(for: envelope, kind: kind, narrowerIn: recordFolder).filter { !hidden.contains($0.backlogID) }
        guard kind == .taxTriage else { return shown }
        let database = recordFolder.appendingPathComponent("taxtriage.sqlite")
        let marks = TaxTriageDatabase.metadata(ofDatabaseAt: database)
        var repaired: Set<String> = []
        // A rebuild that kept an earlier database's rows of a sample no report holds names them under
        // `not_recounted_samples` (`BuildDbCommand+TaxTriageCarried.swift:19`) and neither recounted nor refitted them,
        // so both rows stay (W10-2 review).
        if marks["not_recounted_samples"] == nil {
            if marks[TaxTriageDatabase.fittedBAMSamplesMetadataKey] != nil { repaired.insert("BUILDDB-BAM-FIT") }
            if marks[TaxTriageDatabase.readCountMetadataKey]?.hasPrefix("odr_reads_aligned") == true { repaired.insert("TTREADS") }
            // TT-m2 BIO B1 added `strain_groups` to the mark with the fix, and the recount never rewrites the record of a
            // Run TaxTriage result, which still names the older build (AFFECTED-EXECUTOR-RECOUNT-KEEPS-ROW).
            if marks[TaxTriageDatabase.readCountMetadataKey]?.split(separator: "+").contains("strain_groups") == true {
                repaired.insert("TT-STRAIN-GROUP")
            }
        }
        let cleanup = rowsOfTheLegacyCleanup(underSerialBatch: envelope, database: database)
        return rows.filter {
            (shown.contains($0) || cleanup.contains($0)) && !repaired.contains($0.backlogID) && !hidden.contains($0.backlogID)
        }
    }

    /// The rows of a saved Verify with BLAST… badge, which a result with no `blast-verifications` folder cannot hold.
    static let blastBadgeRowIDs: Set<String> = [
        "BLAST-ESVIRITU-SPECIES", "BLAST-MATES", "BLAST-TIED-BEYOND-FIVE", "BLAST-ESVIRITU-FIRST-WORD", "BLAST-NAME-PHRASE-LEAK",
        "BLAST-NOTAXID-CONTAINMENT",
    ]

    /// The rows of ``AffectedResultKind/taxTriageLegacyCleanup`` that a batch of the old serial runner shows. Such a batch
    /// keeps the root `TaxTriage Serial Batch`, which build-db leaves alone, so only the record beside its database names a
    /// rebuild. When that record is a build-db run that ran the command's own cleanup, its rows hold that record's build,
    /// since a rebuild since TT-m1 keeps `top/` (TT-LEGACY-SERIAL-ROOT-NO-ROW). A later rebuild carries that run as a step
    /// (``carryingTheLegacyCleanup(of:into:)``), whose build the rows hold instead. Any other root reads nothing here.
    static func rowsOfTheLegacyCleanup(underSerialBatch envelope: ProvenanceEnvelope, database: URL) -> [AffectedResultRow] {
        guard envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) == RecordName.taxTriageSerialBatch,
              let record = ProvenanceRecorder.loadEnvelope(fromSidecar: ProvenanceRecorder.fileSidecarURL(for: database)),
              let earlier = legacyCleanupRun(in: record) else { return [] }
        return rows(for: earlier, kind: .taxTriageLegacyCleanup)
    }

    /// The step with which a rebuild keeps the earlier build-db run whose own cleanup deleted `top/` (lane X5-3).
    static let legacyCleanupCarriedStep = "lungfish build-db taxtriage earlier cleanup"

    /// The build-db run whose cleanup deleted `top/`, as a record of its own build: `record` when it is a build-db record
    /// that ran that cleanup, or the run a later rebuild carried in it as ``legacyCleanupCarriedStep``.
    static func legacyCleanupRun(in record: ProvenanceEnvelope) -> ProvenanceEnvelope? {
        guard record.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) == RecordName.buildDbTaxTriage else {
            return nil
        }
        guard let carried = record.steps.first(where: { $0.toolName == legacyCleanupCarriedStep }) else {
            return ranTheLegacyTaxTriageCleanup(record) ? record : nil
        }
        guard let identity = carried.runtimeIdentity else { return nil }
        var earlier = record
        earlier.runtimeIdentity = identity
        earlier.legacyRun = nil
        earlier.steps = []
        return earlier
    }

    /// `envelope`, the record build-db writes over `existing`, with the earlier run whose cleanup deleted `top/` as its
    /// first step, when `existing` ran it at a build TT-LEGACY-CLEANUP-REMOVES-TOP holds or carries it. Build-db writes over
    /// its own earlier record (`BuildDbCommand+Provenance.swift:203-206`), so without the step the row went at the first
    /// rebuild, though `top/` stays gone (AFFECTED-SERIAL-CLEANUP-ROW-LOST-ON-REBUILD). Any other record is left as it is.
    public static func carryingTheLegacyCleanup(
        of existing: ProvenanceEnvelope?, into envelope: ProvenanceEnvelope
    ) -> ProvenanceEnvelope {
        guard let existing, envelope.workflowName == existing.workflowName,
              let earlier = legacyCleanupRun(in: existing),
              !rows(for: earlier, kind: .taxTriageLegacyCleanup).isEmpty else { return envelope }
        let step = existing.steps.first { $0.toolName == legacyCleanupCarriedStep } ?? ProvenanceStep(
            toolName: legacyCleanupCarriedStep, toolVersion: existing.runtimeIdentity.appVersion ?? "unknown",
            argv: existing.argv, runtimeIdentity: existing.runtimeIdentity
        )
        var carried = envelope
        carried.steps = [step] + envelope.steps.filter { $0.toolName != legacyCleanupCarriedStep }
        return carried
    }
}
