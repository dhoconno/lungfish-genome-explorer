// AffectedResultKind.swift - The kinds of result the affected rows speak about
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The kind of result a row of ``AffectedResults/rows`` speaks about.
public enum AffectedResultKind: String, CaseIterable, Sendable {
    case taxTriage
    case esViritu
    case kraken2
    case naoMgs
    case nvd
    case assembly
    case viralRecon, viralReconPrimerBEDWithCR, viralReconStrandlessPrimerBED, bamPrimerTrimStrandlessScheme
    /// A BAM primer trim whose scheme's BED file has old Mac line ends, or Windows ones on a trim that renamed the reference,
    /// so iVar trimmed only the first primer (PRIMER-REWRITE-CRLF-FIRST-LINE, PRIMER-BED-CR-IVAR, review PIV row B).
    case bamPrimerTrimPrimerBEDWithCR
    /// A BAM primer trim whose scheme names more than one sequence, or whose BAM's index lists more than one, so iVar
    /// clipped reads with the primers of another sequence (BAM-PRIMER-TRIM-SEVERAL-SEQUENCES, lane F12).
    case bamPrimerTrimSeveralSequences
    case variantCalls
    case fastqTrim
    /// A FASTQ bundle made by an import that ran a recipe's fastp step.
    case fastqRecipeImport
    /// A sample bundle of a demultiplexing run, or the run's folder. A kind of result the record names, never a type of the sidebar.
    case fastqDemultiplex
    /// The reads that `lungfish extract reads --by-classifier` took from a TaxTriage result, a FASTQ file or bundle. A
    /// kind of result the record names, never a type of the sidebar.
    case taxTriageReadExtraction
    /// Reads extracted from a Kraken2 table in the app, as a bundle or as a file with a sidecar.
    case kraken2AppReadExtraction
    /// A narrower ``fastqDemultiplex``: Cutadapt with a kit the chance floor cannot judge (DEMUX-FLOOR-SATURATED-KIT).
    case fastqDemultiplexSaturatedKit
    /// A narrower ``fastqDemultiplex``: Exact Bare Barcode on reads whose names carry the barcodes (DEMUX-EXACT-BARE-NO-FLOOR).
    case fastqDemultiplexExactBareNames
    /// A narrower ``fastqDemultiplex``: a custom dual definition at Both Ends, no sheet, searched anywhere (DEMUX-DUAL-UNANCHORED).
    case fastqDemultiplexDualSearchedAnywhere
    /// A narrower ``fastqDemultiplex``: a custom dual definition at 5' or 3' End, no sheet, with Cutadapt (DEMUX-DUAL-BARE-REVERSE).
    case fastqDemultiplexDualOneEnd
    /// A demultiplexing run of a custom dual-index definition at Both Ends with no sample sheet that read each secondary
    /// sequence as written, in a definition with two rows whose first barcodes match and whose secondary sequences are
    /// reverse complements, each within the error rate, so a file that lists the i5 primer's barcodes put each row's reads
    /// in the other (DEMUX-DUAL-FORM, BIO-DUAL-FORM item 5). It is a narrower ``fastqDemultiplexDualSearchedAnywhere``, so
    /// every row of that kind names it too.
    case fastqDemultiplexDualFormSwap
    /// A demultiplexing run of a single-index kit, TruSeq Single Index Set A or B or a Custom Definition with one sequence
    /// a row, on a platform that reads one strand, that searched its barcodes at offsets up to a 5' or 3' Distance above 0
    /// with Cutadapt, whose rank put some reads in another sample (DEMUX-SINGLE-OFFSET-SHIFT, BIO-SINGLE-OFFSET item 3). It
    /// is a narrower ``fastqDemultiplex``, so every row of that kind names it too.
    case fastqDemultiplexSingleOffset
    /// A demultiplexing run of the built-in TruSeq HT Dual Index or Nextera XT Index Kit v2 kit, or of a definition made on
    /// one of them or on IDT for Illumina UD Indexes, that searched its index pairs at Both Ends at offsets up to a 5' or 3'
    /// Distance above 0 with Cutadapt, whose rank put some reads in another sample (DEMUX-LINKED-OFFSET-SHIFT,
    /// BIO-LINKED-OFFSET item 3). It is a narrower ``fastqDemultiplex``, so every row of that kind names it too.
    case fastqDemultiplexBuiltInDualOffset
    /// A demultiplexing run of the built-in TruSeq HT Dual Index or Nextera XT Index Kit v2 kit, or of a definition made on
    /// one of them or on IDT for Illumina UD Indexes, at Both Ends, or of a single-index definition two of whose rows share
    /// a name, whose Cutadapt wrote `{name}.fastq.gz` with a name on two lines, so its output past about 202 KB of gzip lost
    /// every read (DEMUX-SHARED-NAME-GZIP, BIO-a). It is a narrower ``fastqDemultiplex``, so every row of that kind names it too.
    case fastqDemultiplexSharedNameGzip
    /// A mapping whose record names two loose read files, outside any `.lungfishfastq` bundle, bound as R1 and R2, which
    /// the mapper paired by position (LOOSE-PAIR-SHORT-MATE, LOOSE-PAIR-OUT-OF-STEP). A mapping of one file, of files
    /// mapped as single reads or of a bundle is no kind.
    case mappingLoosePair
    /// A FASTQ bundle imported from two loose files recorded as R1 and R2, on this Mac or by a plan whose node returned
    /// the bundle (LOOSE-PAIR-OUT-OF-STEP). An import whose recipe let fastp guess the adapter pair is a
    /// ``fastqRecipeImport`` first, even of two loose files, so a row that speaks of the recipe import names both kinds.
    case fastqLoosePairImport
    /// A CZ ID taxon report imported as a result (CZID-REAL-EXPORT-FORMAT).
    case czIdImport
    /// A counts result that a Linux run of an RNA-seq plan returned and the adopt wrote (LOOSE-PAIR-SHORT-MATE,
    /// LOOSE-PAIR-OUT-OF-STEP). The record names no read file, so a pair of loose files staged on the cluster and a pair
    /// of a bundle look alike, and the kind holds every such result.
    case rnaSeqPlanRun
    /// A FASTQ file that `lungfish fastq ingest <R1> --pair <R2>` or `lungfish debug fastq-ingest --pair` wrote from two
    /// loose files, which the ingestion pipeline paired by position (FASTQ-INGEST-PAIR-NO-MATE-CHECK, BIO-ROUTES-5
    /// item 2). A cut R2 stopped after the tool, so its row has only the out-of-step words, as the row of
    /// ``fastqLoosePairImport`` has.
    case fastqIngestLoosePair
    /// The reads `lungfish fastq ribodetector` or `lungfish fastq deacon-ribo` kept from two loose files, which the tool
    /// paired by position (RIBODETECTOR-TWO-FILES-NO-MATE-CHECK and DEACON-RIBO-TWO-FILES-NO-MATE-CHECK,
    /// BIO-AFFECTED-14223).
    case fastqRiboFilterLoosePair
    /// A TaxTriage result whose root record is a `lungfish build-db taxtriage` run that ran the command's own cleanup,
    /// which deleted `top/` until TT-m1 (TT-LEGACY-CLEANUP-REMOVES-TOP): an older run or an import that a build rebuilt
    /// without `--no-cleanup`. It is a narrower ``taxTriage``. A TaxTriage result whose record names it shows the rows of
    /// both kinds (``AffectedResults/rows(for:kind:)``), so no row of ``taxTriage`` names it.
    case taxTriageLegacyCleanup
    /// A demultiplexing run that Demultiplex… of the Demux tab started, whose definition is `<dataset> demux plan <12
    /// hex>.csv` (DEMUXPLAN-LIMITS-S3-GROUP). The run's record shows its rows beside those of its own demultiplexing kind.
    case fastqDemultiplexPlanRun
    /// Merged reads whose record holds the step `lungfish fastq merge count-duplicates` (MERGE-COUNTED-INVENTED-Q).
    case fastqCountedMerge
    /// A result whose record is a sample metadata import's, which replaced the run's. The first case is a 12S result
    /// (TWELVES-IMPORT-REPLACES-RUN-RECORD), the second a TaxTriage, EsViritu, Kraken 2 or NAO-MGS result
    /// (RECORDS-AFFECTED-OTHER-RESULT-TYPES), which shows its rows beside those of its own kind, and the third a result whose
    /// record `lungfish-cli import metadata` wrote over the run's (IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD).
    case twelveSRunRecordReplaced, resultRunRecordReplaced, cliMetadataImportReplacedRunRecord
    /// A taxa-collection folder whose in-place ingest removed an original and kept no step of its extraction record
    /// (PAIRING-RECORD-LOST). A pair ingested in place is ``fastqIngestLoosePair`` and shows these rows beside its own.
    case fastqIngestDroppedExtractionRecord
    /// A genotyping result whose record holds the step of a reused sample checkpoint (TTL-ONT-CHECKPOINT-REUSE), and the folder `lungfish genotype export-labkey` writes (LABKEY-READS-SUPPORTING-SUBSTRING).
    case genotypeCheckpointReuse, genotypeLabKeyExport
    /// A region bundle that `lungfish extract sequence --bundle` or the window wrote from a source bundle
    /// (ANNOT-EXPORT-MISSING-TRACK, EXTRACT-SAME-SITE-DEDUP), and its narrower kind of a New Bundle of several parts.
    case sequenceExtractionBundle, sequenceExtractionNewBundleParts
    /// A GFF3 or GTF import's track or bundle (ANNOT-IMPORT-SAME-SITE-DEDUP), two kinds of AFF5, a primer scheme of AFF6, AFF9's count.
    case annotationTrackImport, annotationBEDTrackOneLine, variantSampleMetadataImport, primerSchemeImportCounts, variantDeletionStaleCount
    /// A narrower ``variantCalls`` whose iVar step got no annotation file, so codon merging was off (ANNOT-EXPORT-MISSING-TRACK).
    case variantCallsWithoutCodonMerging
    /// A reference bundle a Geneious import decoded from a Geneious document (GENEIOUS-XML-INTERVAL-PLUS-ONE).
    case geneiousReferenceImport
    /// A demux run whose kit could give two samples one output, or cannot be read (DEMUX-SHARED-NAME-CASE-FOLD).
    case fastqDemultiplexOutputNamesCouldClash
    /// An RNA-seq result `lungfish import rnaseq` read from one count table (RNASEQ-IMPORT-TPM-AS-COUNTS).
    case rnaSeqCountTableImport
    /// A sample bundle of `lungfish fastq ont-fluidigm-samples` (FLUIDIGM-CHIMERA-INSERT).
    case ontFluidigmSampleSplit
    /// Narrower ``fastqDemultiplex`` kinds (EXACT-BARE-FLUIDIGM-TAGS, then lane AFF7's rows C and D, then lane PBOV's row).
    case fastqDemultiplexExactBareFluidigm, fastqDemultiplexPlanStaleThreePrimeCell, fastqDemultiplexONTOverlapThree, fastqDemultiplexPacBioOverlapThree
    /// A narrower ``fastqDemultiplex``: Cutadapt with a PacBio single-end kit, searched anywhere in a read (HIFI-PACBIO-SINGLE-END-ANYWHERE).
    case fastqDemultiplexPacBioSingleEndAnywhere
    /// Reads `lungfish alignment read extraction` took by read group (RG-FILTER-UNTAGGED-RECORDS).
    case alignmentReadGroupExtraction
    /// Narrower ``sequenceExtractionBundle`` kinds (EXTRACT-STRAND-HELP, then two flank kinds of lane AFF7).
    case sequenceExtractionStrandOrder, sequenceExtractionMixedStrandFlanks, sequenceExtractionOutOfOrderFlanks
    /// Narrower kinds. The first two are of ``fastqDemultiplex`` (DEMUX-CHECK-PLACED-READS and AFFECTED-IDT-UD-PLANS-12803-12972),
    /// the last is of ``variantCalls``, whose iVar step got an annotation file, so codon merging was on (IVAR-CODON-MERGE-EDGES).
    case fastqDemultiplexPlacedReadsCheck, fastqDemultiplexIDTTablePairs, variantCallsWithCodonMerging
    /// An `RNA-seq export` folder, which no row names, and its narrower kinds, read with its files (lanes AFF4 and AFF9).
    case rnaSeqExport, rnaSeqPseudobulkExportAnimalTwice, rnaSeqBulkExportAnimalTwice, rnaSeqExportComBatSeq
    case rnaSeqExportFilterOnLastTerm, rnaSeqExportNameEdges, rnaSeqExportAnimalTwiceOtherLevel
    /// A narrower ``rnaSeqExport``: a bulk export whose sheet left animal blank and kept each animal under donor, subject or
    /// individual, which no build before lane ANIMAL's fix read (RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN).
    case rnaSeqBulkExportAnimalInOtherColumn
    /// A reference bundle `bundle create` made from a gzipped VCF whose track stores a count of 0 (VCF-GZ-BUNDLE-CREATE-ZERO-COUNT).
    case bundleCreateGzipVariantZeroCount
    /// A GenBank file `lungfish convert` wrote from a GenBank file whose circular record it may have written as linear
    /// (GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN).
    case genBankExportCircularRecord
    /// A Variants table `lungfish bundle export-annotation-table` wrote under filter bar text a released build misread
    /// (VARIANT-BAR-NEGATED-FILTER-TYPE).
    case variantTableExportNegatedRule
    /// A Variants table `lungfish bundle export-annotation-table` wrote under the ClinVar Pathogenic chip or a `~` rule on a
    /// ClinVar significance key, which a released build matched on `CLNDN` when the file had no `CLNSIG`
    /// (VARIANT-CLINVAR-CLNDN-MATCH).
    case variantTableExportClinvarDiseaseName
    /// An Annotations table `lungfish bundle export-annotation-table` wrote under filter bar text a released build misread
    /// (ANNOTATION-BAR-DROPPED-RULE).
    case annotationTableExportDroppedRule
    /// An Annotations table exported with a type rule disjoint from the recorded type buttons.
    case annotationTableExportTypeConflict
    /// A multi-row annotation export that could have used Select Related Gene Features.
    case annotationRelatedSelection
    /// A narrower ``sequenceExtractionBundle``: the extraction of a feature whose ascending parts touch the first and the last
    /// base of a circular source record, which a released build read as the box (CIRCULAR-SPAN-AND-FLANKS-LINEAR-BOX).
    case sequenceExtractionFeatureAcrossOrigin
    /// A GenBank file `lungfish convert` wrote from a bundle with its annotations, holding a GFF3 CDS partial at one end that
    /// a released build wrote as complete (GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE).
    case genBankExportGFF3Partial
    /// A reference bundle `NativeBundleBuilder` built with a BED annotation file (`bundle create`, or `import fasta` before 51b7d6a96),
    /// which cut a feature whose end ran past a circular record's length at the last base
    /// (GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED). It is no ``annotationBEDTrackOneLine``, which names a BED track attached with a
    /// carriage return (ANNOTATION-BED-CRLF-ONE-LINE).
    case annotationBEDBundleBuild
    /// A reference bundle a GenBank download built with its NCBI GFF3 track, whose conversion wrote the track's database
    /// (GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS and GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART).
    case genBankDownloadGFF3Track
    /// A narrower ``sequenceExtractionBundle``: the extraction from a bundle of a variant track that names the extracted
    /// chromosome otherwise, whose calls in the region the viewer shows and a released build did not copy
    /// (EXTRACT-VARIANT-ZERO-CALL-ALIAS).
    case sequenceExtractionVariantChromosomeAlias
    /// A reference bundle that `lungfish extract contigs` made of a whole sequence of a loose FASTA file, under a name whose
    /// first word is that sequence's, the record of Save as Bundle of a feature (EXTRACT-BUNDLE-FEATURE-NAMED-LIKE-SEQUENCE).
    case contigsBundleNamedLikeASequence
    /// A Variants table exported under the ClinVar chip's match, which a released build ran on the whole value and so left
    /// out a value joining a pathogenic term to a Conflicting one (VARIANT-CLINVAR-JOINED-VALUE-LEFT-OUT), and before 17186
    /// ran as `LIKE '%athogenic%'` and so kept a pure Conflicting value (VARIANT-CLINVAR-CHIP-COUNTS-CONFLICTING).
    case variantTableExportClinvarJoinedValue
    /// A Variants table exported under the High impact (Biological) chip, which a released build ran on a database with no
    /// `variant_info` by a pattern over the INFO text (VARIANT-CALLED-HIGH-IMPACT-RAW-INFO).
    case variantTableExportRawInfoHighImpact
    /// A Variants table exported from a bundle whose variant databases total 25 GB or more, where a released build turned
    /// off a filter it could not run with no words (VARIANT-CLINICAL-PROFILE-LARGE-DB-NO-CLINVAR).
    case variantTableExportLargeSetFilterDropped
    /// A genotype result of the sample-bundle route, which a released build made with a row held by 1 read counted as a
    /// call (FLD-CHIMERA-HIGH-ERROR-WRONG-SAMPLE, review FLDFIX Q5 item 2).
    case ontSampleBundleGenotype
    /// A genotype result of `fastq genotype` in auto mode on two or more inputs that took the short-read route, which a
    /// released build took for Oxford Nanopore reads too (FLD-AUTO-MODE-ONT-TAKES-ILLUMINA-ROUTE).
    case genotypeAutoModeShortReadRoute
    /// A genotype result of the sample-bundle or short-read route whose record is the one the app's sample metadata import
    /// wrote over the run's up to cc18a4e12, so its route and its run's build are gone. Only the Inspector names it, from
    /// the result type (``AffectedResults/isAGenotypeRunRecordAnImportReplaced(_:)``, lane AFF4F, review AFF4E F1).
    case genotypeRunRecordReplaced
    /// A narrower ``viralRecon``: a run whose staged `--gff` was exported from the reference bundle's annotation database,
    /// whose CDS lines across the origin a released build wrote with phases in coordinate order (GFF3-EXPORT-CDS-PHASE-ACROSS-ORIGIN).
    case viralReconAnnotationFromDatabase
    /// A reference bundle a bundle merge built with the leaves' annotations, which a released build kept as one part when a
    /// row was not a CDS and had several parts (GFF3-EXPORT-NON-CDS-ACROSS-ORIGIN-ONE-LINE and the two GFF3-MERGE rows).
    case referenceBundleMergeWithAnnotations
}
