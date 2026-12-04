// AffectedResults+Sweep20261128.swift - The affected rows of the S1 fixes from the sweep of 2026-11-28 on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension AffectedResults.RecordName {
    /// A Geneious import, the record of its collection folder (`GeneiousImportCollectionService.swift:696`) and of each
    /// reference bundle it made, which the rehydrator names (`:98`, `ReferenceBundleImportProvenanceRehydrator.swift:83-86`).
    public static let geneiousImport = "Geneious Import"
    /// `lungfish import rnaseq`, the root record of the RNA-seq result it writes (`ImportRNASeqSubcommand.swift:250-252`).
    public static let rnaSeqImport = "RNA-seq import"
    /// `lungfish fastq ont-fluidigm-samples`, the record of the run and of each sample bundle it wrote
    /// (`FastqONTFluidigmSamplesSubcommand.swift:128-129`).
    public static let ontFluidigmSamples = "lungfish fastq ont-fluidigm-samples"
    /// The record of reads taken from an alignment (`AlignmentReadExtractionInvocation.swift:87`).
    public static let alignmentReadExtraction = "lungfish alignment read extraction"
}

extension AffectedResults {
    /// The rows of the S1 fixes from the sweep of 2026-11-28 on (lanes L11, AFF and AFF2), and the TaxTriage control row that
    /// Preview 2026.11.1 lacked. Stable 2026.11.21 (15190) lacks the nf-core fix, which Preview 2026.11.22 (15276) holds, and
    /// Preview 2026.11.23 (15288) lacks the fix of every other row here. The Geneious name-space row ends at 15190 too
    /// (lane X5-3). TRANSLATION-FRAME-WINDOW-START moved a label and wrote no result, so it has no row.
    static let sweep20261128Rows: [AffectedResultRow] = [
        // 8ce9b923e (4367) staged a Viral Recon run's inputs under names that kept their case, so two names that differ only
        // in capital letters were one copy on a Mac volume (L8-BIO). Only an input whose path held a space was staged
        // (`NFCoreLaunchStaging.swift:116-133`), so the words name both, as the 2026.11.22 notes do. A Viral Recon result
        // takes its kind from its folder's tool, so the row holds every such result, and its words start with "If".
        AffectedResultRow(
            backlogID: "NFCORE-STAGED-COPY-CASE-ONLY-CLASH", kinds: [.viralRecon], firstBuild: 4367, lastBuild: 15190,
            sentence: "If two input files of this run had names that differ only in capital letters and paths that held "
                + "a space, such as ref seq.fasta and REF seq.fasta, the version that ran it could give Viral Recon the "
                + "contents of one file for both, with no warning.",
            whatToDo: "If so, run Viral Recon again with this version, which keeps each file apart.",
            fixCommit: "d8f74d7f6"
        ),
        // 60f757373 (1695) wrote a sequence name whole into the GFF3 seqid of a decoded Geneious document, while the bundle
        // names a sequence by the first word of its FASTA header, so a name with a space lost its features to no view.
        // 93666a80c (15198) writes one name with underscores into both. The record cannot show the names, so "If".
        AffectedResultRow(
            backlogID: "GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN", kinds: [.geneiousReferenceImport], firstBuild: 1695,
            lastBuild: 15190,
            sentence: "If a sequence of this Geneious import had a space in its name, such as HBB region, the version "
                + "that imported it named the sequence HBB and kept its annotations under the whole name, so no view "
                + "shows them.",
            whatToDo: "If so, import the Geneious file again with this version, which names the sequence HBB_region.",
            fixCommit: "93666a80c"
        ),
        // 60f757373 (1695), the first build of v0.4.0-alpha.6, stored each feature read from a Geneious XML document one base
        // to the right (G1-BIO should-fix 1). Features of a binary sidecar were right, so the words say "can".
        AffectedResultRow(
            backlogID: "GENEIOUS-XML-INTERVAL-PLUS-ONE", kinds: [.geneiousReferenceImport], firstBuild: 1695,
            lastBuild: 15288,
            sentence: "Features imported from Geneious files with version 2026.11.23 or earlier can sit one base to the "
                + "right.",
            whatToDo: "Import the Geneious file again with this version.",
            fixCommit: "66cdd0421"
        ),
        // c7e9e3bb3 (12523, lane TTNOTCHECKED, also TAXTRIAGE-SAMPLE-NAMES-OLD-RESULT) made such a control read Not checked,
        // first in Preview 2026.11.2. TAXTRIAGE-FAILED-CONTROL-READS-CLEAN ends at 12045, so Preview 2026.11.1 had no row
        // (AFFECTED-TABLE-BUILD-GAPS). BIO-a starts the row after 12045 and leaves unpublished candidates out.
        AffectedResultRow(
            backlogID: "TAXTRIAGE-CONTROL-PARTIAL-RESULT", kinds: [.taxTriage], firstBuild: 12046, lastBuild: 12518,
            sentence: "If this run had a negative control, the version that made it could show that control as clean when "
                + "one of its steps was skipped, or when TaxTriage gave it the same name as another sample, so the organism "
                + "matrix and the batch report could say No for contamination.",
            whatToDo: "Export the organism matrix, the results table and the batch report again with this version, which "
                + "says Not checked instead of No when a control was only partly checked.",
            fixCommit: "c7e9e3bb3"
        ),
        // 4de448dfa (354), the first cutadapt demultiplexing, named each output after its barcode or sample, beside the output
        // unassigned (PROBE-S row 3). F1 refuses two samples whose output names a Mac disk takes for one, and a sample named
        // unassigned (c9058b3e1). The CLI has no sample sheet, so the record's kit names every output, and only a run whose kit
        // could clash, or cannot be read, names the narrower kind (AFF-BIO ruling R1). An unreadable kit keeps the "If" words.
        AffectedResultRow(
            backlogID: "DEMUX-SHARED-NAME-CASE-FOLD", kinds: [.fastqDemultiplexOutputNamesCouldClash],
            firstBuild: 354, lastBuild: 15288,
            sentence: "If two samples of this run had names that differ only in capital letters, spaces or symbols, such as "
                + "S1 and s1, or a sample was named unassigned, the version that ran it could keep one set of reads in the "
                + "shared file and lose the other with no warning.",
            whatToDo: "If so, rename one of the samples and run Demultiplex Barcodes again with this version.",
            fixCommit: "c9058b3e1"
        ),
        // PROBE-S1 item 4 (W8-5 review R6). A GFF3 import joined the lines whose ID was "." or empty into one row of several
        // blocks, and so did a bundle built with a GFF3 file. CDS lines were joined by ID from f65e155b1 (116), and lines of
        // every type from f240120f3 (14689). 10b45d3d2 landed as 30a49128d. The record cannot tell a placeholder ID from a
        // real one, so the words start with "If".
        AffectedResultRow(
            backlogID: "MULTIPART-PLACEHOLDER-ID-MERGES-SEPARATE-FEATURES", kinds: [.annotationTrackImport], firstBuild: 116,
            lastBuild: 15288,
            sentence: "If this track came from a GFF3 file whose lines carried the placeholder ID \".\" or an empty ID, the "
                + "version that imported it could join those lines into one feature with several parts, so the feature "
                + "count could be too low and the joined feature could span unrelated regions.",
            whatToDo: "Import the GFF3 file again with this version, which keeps each such line as its own feature, then "
                + "remove the old track.",
            fixCommit: "30a49128d"
        ),
        // RNASEQ-S1 (lane R2). From its first table import, 1954e0f07 (13236), `import rnaseq` took a table of TPM, CPM or FPKM
        // values as counts. 640fe77a8 refuses a table of TPM or CPM values, and FPKM stays a Known limit (RNASEQ-S1 Q6). The
        // record cannot tell the values, so the words start with "If".
        AffectedResultRow(
            backlogID: "RNASEQ-IMPORT-TPM-AS-COUNTS", kinds: [.rnaSeqCountTableImport], firstBuild: 13236, lastBuild: 15288,
            sentence: "If this result was imported from a table of TPM, CPM or FPKM values, the version that imported it took "
                + "those values as counts with no warning, so DESeq2 and edgeR give false p-values on it.",
            whatToDo: "If so, import a table of counts, such as salmon's NumReads, or import the salmon folders themselves.",
            fixCommit: "640fe77a8"
        ),
        // FLD-BIO (FLUIDIGM-CHIMERA-INSERT). A read that held two amplicons read from the reverse strand was cut beside the
        // other amplicon's barcode, 375 of 36,000 at 1% joined reads. FLD rounds 1 to 4 end in c5a8bd057. The old cut came
        // with the materializer in b2be7b9dd (2428). The record cannot tell a joined read, so the words start with "If".
        // Reads of one amplicon gave the same bundles.
        AffectedResultRow(
            backlogID: "FLUIDIGM-CHIMERA-INSERT", kinds: [.ontFluidigmSampleSplit], firstBuild: 2428, lastBuild: 15288,
            sentence: "If a read of this run held two amplicons both read from the reverse strand, the version that made it "
                + "could put one amplicon's sequence in another sample's bundle.",
            whatToDo: "Run ONT Fluidigm Sample Split again with this version, which says how many reads held joined amplicons "
                + "and cuts each sequence beside the barcode that named its sample.",
            fixCommit: "c5a8bd057"
        ),
        // FLD-BIO (EXACT-BARE-FLUIDIGM-TAGS). Exact Bare Barcode, from 4389cd101 (2135), searched the whole read, and CS1 holds
        // the reverse complement of FLD0018, so a kit that holds it took every CS1-first read (3,000 of 3,000). 0fa6b7f91
        // refuses such a run. The record names no tag count, so the words start with "If".
        AffectedResultRow(
            backlogID: "EXACT-BARE-FLUIDIGM-TAGS", kinds: [.fastqDemultiplexExactBareFluidigm], firstBuild: 2135,
            lastBuild: 15288,
            sentence: "If the reads of this run carried the Fluidigm CS1 or CS2 tag, the version that ran it put them in the "
                + "wrong samples, because the CS1 tag holds the reverse complement of barcode FLD0018.",
            whatToDo: "If so, split these reads again with ONT Fluidigm Sample Split for ONT reads, or with the engine Read "
                + "Names for MiSeq reads whose index is in the read names.",
            fixCommit: "0fa6b7f91"
        ),
        // Lane RGU (RG-FILTER-UNTAGGED-RECORDS). samtools keeps a record with no RG tag under -r, so a read-group filter put
        // such records in every sample's reads until 7a8fe57bb added -n. The record names readGroups from d0c533838 (8535).
        // LGE's own mappings tag every record, so the words start with "If".
        AffectedResultRow(
            backlogID: "RG-FILTER-UNTAGGED-RECORDS", kinds: [.alignmentReadGroupExtraction], firstBuild: 8535,
            lastBuild: 15288,
            sentence: "If the alignment file had reads with no read group, the version that made this file wrote those reads "
                + "into the extracted reads of every sample, so it can hold reads of other samples.",
            whatToDo: "Extract the sample's reads again with this version, which leaves out reads with no read group.",
            fixCommit: "7a8fe57bb"
        ),
        // PROBE-S1 items 1 to 3 and lane STR (EXTRACT-STRAND-HELP). An unturned minus feature kept a minus label on plus bases,
        // an unturned minus join came in transcription order with plus bases, and a turned plus join came as RC(A)+RC(B).
        // f15ef75d8 landed as bbed7e7ea (`rulings/STR-LANDING.md`). The join order came with 8260be365 (5097), and `--strand`
        // with 3194c5a07. Circular and nested joins stay GENBANK-LOCATION-MODEL.
        AffectedResultRow(
            backlogID: "EXTRACT-STRAND-HELP", kinds: [.sequenceExtractionStrandOrder], firstBuild: 5097, lastBuild: 15288,
            sentence: "If this bundle holds a minus-strand feature taken with Reverse complement off, or a feature of several "
                + "parts joined with Reverse complement on, the version that made it could label plus-strand bases as "
                + "minus-strand or join the parts in the wrong order.",
            whatToDo: "Extract the feature again with this version, which labels plus-strand bases and joins the parts in "
                + "order.",
            fixCommit: "bbed7e7ea"
        ),
        // Lane AFF3, review W8-1 rows 1 to 4 (ruling 4.2) in one row: DEMUX-FIT-IUPAC-LETTERS (54d367b49),
        // DEMUX-FLOOR-NULL-HOLDS-SET-ASIDE-READS (5cfb2f6f4), DEMUX-PAIRED-AMBIGUOUS-COUNT (8d77b4792) and
        // DEMUX-OFFSET-AHEAD-AT-A-ZERO-END (c579cd0a9). The check (3cc65e2c4) first shipped in Preview 2026.11.13 (13924).
        // Stable 2026.11.14 (13927), a patch of 2026.11.7, lacks it, and ``patchBuilds`` reads it so.
        AffectedResultRow(
            backlogID: "DEMUX-CHECK-PLACED-READS", kinds: [.fastqDemultiplexPlacedReadsCheck], firstBuild: 13924,
            lastBuild: 15288,
            sentence: "If this run's Custom Definition has barcodes with letters such as R or Y, or the run searched dual "
                + "indexes with one Distance at 0, or it set aside reads that fit two barcodes equally, the version that ran "
                + "it could put reads in the wrong sample or in Unassigned, take a real sample for chance matches, or "
                + "overcount the reads of paired input it sent to Unassigned.",
            whatToDo: "If so, run Demultiplex Barcodes again with this version and redo what was made from its sample "
                + "files, such as mappings, assemblies and counts, but if the input was paired and only the last case "
                + "holds, only the Unassigned count was wrong and the sample files are right.",
            fixCommit: "c579cd0a9"
        ),
        // Lane AFF3, review W8-6 ruling 4.1 (a). 6a39102ac (13070) merged a codon's changes when each was above Consensus AF,
        // which shows that most reads carry them all only for two changes at 0.75 or more. 6b8c0e689 landed as 2029aff50.
        // Calls with no annotation file merged nothing. Stable 2026.11.14 runs the older merge, which IVAR-CODON-MERGE holds.
        AffectedResultRow(
            backlogID: "IVAR-CODON-MERGE-EDGES", kinds: [.variantCallsWithCodonMerging], firstBuild: 13070, lastBuild: 15288,
            sentence: "If this run's Consensus allele frequency was below 0.75, or a codon held three changes, the version "
                + "that made these iVar calls could join the changes of one codon into one record even when their "
                + "frequencies did not show that most reads carry them all.",
            whatToDo: "If so, call variants again with this version.",
            fixCommit: "2029aff50"
        ),
        // Lane AFF3, review W10-1 R3 (a). From 643048da5, first in Preview 2026.11.3 (12803), the Demux tab's Demultiplex
        // button wrote a definition whose `# kit:` line names IDT for Illumina UD Indexes with the pairs of its built-in table.
        // FIX-IDT (734e00d5a) refused it from Preview 2026.11.8, and Stable 2026.11.14, a patch of 2026.11.7, lacks the
        // refusal. Only a record whose definition can be read names the kit.
        AffectedResultRow(
            backlogID: "AFFECTED-IDT-UD-PLANS-12803-12972", kinds: [.fastqDemultiplexIDTTablePairs], firstBuild: 12803,
            lastBuild: 12972,
            sentence: "This run's definition holds index pairs from the table Lungfish built in for IDT for Illumina UD "
                + "Indexes, which was never checked against Illumina's index sheet and repeats each i5 index every eight "
                + "rows, so the version that ran it could put reads under the wrong sample.",
            whatToDo: "Run Demultiplex Barcodes again with this version, with a Custom Definition of the i7 and i5 sequences "
                + "from your index sheet.",
            fixCommit: "734e00d5a"
        ),
        // X1-6 (IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD, review X1-6 R2). From 2354e122b, older than any build a row
        // can name, `lungfish-cli import metadata --bundle` wrote its own record over the result's. RECORDS fixed only the
        // app's import, whose two rows end at 14223, so this row starts at 14224 and no result shows two sentences.
        // f5a226bc0 joins the CLI's import too, and no tag holds it. The other kinds' folders cannot show that a run record
        // was there, so the words say "may have".
        AffectedResultRow(
            backlogID: "IMPORT-METADATA-CLI-OVERWRITES-RUN-RECORD", kinds: [.cliMetadataImportReplacedRunRecord],
            firstBuild: 14224, lastBuild: 15288,
            sentence: "A sample metadata import by lungfish-cli may have replaced the record of the run that made this "
                + "result, so its command, times and tool versions are gone.",
            whatToDo: "Run the analysis again, or import the original NAO-MGS or NVD results again, then import the "
                + "metadata with this version.",
            fixCommit: "f5a226bc0"
        ),
    ]

    /// Whether `envelope` is the record `lungfish-cli import metadata` wrote, whose argv starts with the CLI's name and the
    /// command (`MetadataSubcommand.swift:146-159`). The app's import names the app and `import-sample-metadata`
    /// (`SampleMetadataBundleImportService.swift:76-82`), so its record is never one.
    /// The name is the literal the builds up to 15288 wrote, not `CLICommandIdentity.executableName`, so a later
    /// rename of the executable cannot change which records this row reaches.
    static func isTheRecordOfACLIMetadataImport(_ envelope: ProvenanceEnvelope) -> Bool {
        isTheRecordOfAMetadataImport(envelope)
            && Array(envelope.argv.prefix(3)) == ["lungfish-cli", "import", "metadata"]
    }

    /// Whether `envelope`, a `Geneious Import` record, is that of a reference bundle decoded from a Geneious document. That
    /// route names the document, a `.geneious` or `.xml` file (`GeneiousPackedSequenceExtractor.swift:110-112`), in
    /// `source_relative_path`. The route of a standalone reference names the reference file there, which was imported as it
    /// stood, and the collection folder's record names no file.
    static func decodedFromAGeneiousDocument(_ envelope: ProvenanceEnvelope) -> Bool {
        guard case .string(let path)? = envelope.options.explicit["source_relative_path"] else { return false }
        let ext = URL(fileURLWithPath: path.trimmingCharacters(in: .whitespacesAndNewlines)).pathExtension.lowercased()
        return ext == "geneious" || ext == "xml"
    }

    /// Whether `envelope`, an `RNA-seq import` record, read one count table. Only that route records `unit` as text, the unit
    /// `--unit` gave (`ImportRNASeqSubcommand.swift:96-100`). Salmon and single-cell folders record it as null.
    static func importedACountTable(_ envelope: ProvenanceEnvelope) -> Bool {
        if case .string? = envelope.options.explicit["unit"] { return true }
        return false
    }

    /// The kind of a sample bundle of ONT Fluidigm Sample Split, and of reads taken from an alignment by read group, roots
    /// that ``kindOfAnotherRoot(_:)`` reads after an in-place ingest.
    static func kindOfASampleSplitOrAlignmentExtraction(_ envelope: ProvenanceEnvelope) -> AffectedResultKind? {
        switch envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) {
        case RecordName.ontFluidigmSamples: return .ontFluidigmSampleSplit
        case RecordName.alignmentReadExtraction: return tookReadsOfReadGroups(envelope) ? .alignmentReadGroupExtraction : nil
        default: return nil
        }
    }

    /// Whether a record of reads taken from an alignment names a read-group filter (`AlignmentReadExtractionInvocation.swift:143`).
    static func tookReadsOfReadGroups(_ envelope: ProvenanceEnvelope) -> Bool {
        let named = envelope.options.explicit["readGroups"] ?? envelope.options.resolvedDefaults["readGroups"]
        if case .array(let groups)? = named { return !groups.isEmpty }
        return false
    }

    /// Whether an extraction took a minus-strand feature unturned, or a joined feature turned, the cases whose label or bases
    /// the old build got wrong (EXTRACT-STRAND-HELP). Only the command names the strand (`--strand -`,
    /// `SequenceExtractionPipeline.swift:322`), so a turned join that names none keeps the kind.
    static func tookAStrandTheOldBuildGotWrong(_ envelope: ProvenanceEnvelope) -> Bool {
        let argv = envelope.argv
        let minus = argv.contains("--strand=-") || zip(argv, argv.dropFirst()).contains { pair in pair == ("--strand", "-") }
        let named = envelope.options.explicit["reverse_complement"] ?? envelope.options.resolvedDefaults["reverse_complement"]
        var turned = argv.contains("--reverse-complement")
        if case .boolean(let value)? = named { turned = value }
        return minus ? !turned : turned && askedForJoinedExons(envelope)
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt run that the check of placed reads read, which alone
    /// records `ambiguousReads` (`FastqCommand.swift:512`), in a case review W8-1 found wrong (ruling 4.2): a definition
    /// whose barcodes hold an IUPAC letter other than N, or that cannot be read; dual lines (no `ambiguousReadsEnds`) with
    /// one Distance at 0 and the other above; or reads set aside from paired input (`mateCalls`) or from 5' lines, whose
    /// floor measured them. Exact Bare Barcode, Read Names and the Fluidigm kit never reach the check. It reads the
    /// definition with `recordFolder` (``recordedCustomKit(_:recordFolder:)``).
    static func reachedAFaultOfTheCheckOfPlacedReads(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        func number(_ value: ParameterValue?) -> Double? {
            switch value {
            case .integer(let value)?: return Double(value)
            case .number(let value)?: return value
            default: return nil
            }
        }
        guard let setAside = number(options["ambiguousReads"]) else { return false }
        let ends = options["ambiguousReadsEnds"]
        let zeroEnds = ["maxDistanceFrom5Prime", "maxDistanceFrom3Prime"].filter { (number(options[$0]) ?? 0) == 0 }
        if ends == nil, zeroEnds.count == 1 { return true }
        var paired = false
        if case .dictionary(let mates)? = options["mateCalls"] { paired = (number(mates["pairs"]) ?? 0) > 0 }
        if setAside > 0, paired || ends == .string(DemultiplexingPipeline.SearchedEnds.fivePrime.rawValue) { return true }
        guard let kit = recordedCustomKit(options, recordFolder: recordFolder) else {
            return !["kit", "resolvedKit"].contains { key in
                if case .string(let id)? = options[key] { return BarcodeKitRegistry.kit(byID: id) != nil }
                return false
            }
        }
        let iupac = Set("RYSWKMBDHV")
        return kit.barcodes.contains { ($0.i7Sequence + ($0.i5Sequence ?? "")).uppercased().contains(where: iupac.contains) }
    }

    /// Whether a `lungfish fastq demultiplex` record names a definition whose `# kit:` line names IDT for Illumina UD Indexes
    /// and whose rows hold a pair of that kit's built-in table, the file FIX-IDT refuses
    /// (``DemultiplexingPipeline/requireVerifiedKitSequences(of:)``). A definition that cannot be read names no kit. It
    /// reads the definition with `recordFolder` (``recordedCustomKit(_:recordFolder:)``).
    static func heldTheIDTUDTablePairs(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        guard let kit = recordedCustomKit(envelope.options.explicit, recordFolder: recordFolder),
              kit.sourceKitID == BarcodeKitRegistry.idtUDIndexes.id else { return false }
        return (try? DemultiplexingPipeline.requireVerifiedKitSequences(of: kit)) == nil
    }
}
