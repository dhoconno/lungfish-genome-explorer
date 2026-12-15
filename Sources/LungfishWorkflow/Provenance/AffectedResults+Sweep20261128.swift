// AffectedResults+Sweep20261128.swift - The affected rows of the S1 fixes from the sweep of 2026-11-28 on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import SQLite3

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
    /// `lungfish rnaseq export`, the record inside the folder it writes (`RNASeqExportFolder.swift:113`), and that of a
    /// single-cell export, which names no comparison (`RNASeqExportCells.swift:52`).
    public static let rnaSeqExport = "RNA-seq export"
    /// `lungfish primers import` (`PrimerCommand.swift:150`) and the Import Center's primer scheme import
    /// (`PrimerSchemeImportViewModel.swift:102`), the record each writes in the `.lungfishprimers` bundle it makes.
    public static let primersImport = "lungfish primers import"
    public static let importCenterPrimerSchemeImport = "Lungfish Import Center primer scheme import"
    /// `lungfish genotype export-labkey`, the record in the folder it writes (`GenotypeExportLabKeySubcommand.swift:97`).
    public static let genotypeExportLabKey = "genotype.export.labkey"
    /// `lungfish-cli bundle create`, the root and step of the record it writes over the builder's (`BundleCreateSubcommand.swift:229-232`).
    public static let bundleCreate = "lungfish bundle create"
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
        // Stable 2026.11.14 (13927), a patch of 2026.11.7, lacks it, and ``patchBuilds`` reads it so. A single-index run at
        // Both Ends writes linked lines, which the zero-end case reached too (c579cd0a9), so the words name both.
        AffectedResultRow(
            backlogID: "DEMUX-CHECK-PLACED-READS", kinds: [.fastqDemultiplexPlacedReadsCheck], firstBuild: 13924,
            lastBuild: 15288,
            sentence: "If this run's Custom Definition has barcodes with letters such as R or Y, or the run had one "
                + "Distance at 0 and the other above 0 while it searched dual indexes or one barcode per sample "
                + "at Both Ends, or it set aside reads that fit two barcodes equally, the version that ran it could "
                + "put reads in the wrong sample or in Unassigned, take a real sample for chance matches, or "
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
        // Lane AFF4, ruling BIO-A row A (X1-7F). From 224e7e981 (13317), first in 2026.11.10, the export's scripts counted
        // each column as an animal, and from 5d59e4a2a (13464) a pseudobulk record names `minimumAnimals`. d1206913d refuses
        // the design and 36c663422 is X1-7F's last code commit. Only a compared level that holds two columns of one animal
        // in the folder's own `samples.tsv` shows the row (``narrowerKindsOfAnRNASeqExport(_:recordFolder:)``).
        AffectedResultRow(
            backlogID: "RNASEQ-PSEUDOBULK-ANIMAL-NOT-MODELED", kinds: [.rnaSeqPseudobulkExportAnimalTwice], firstBuild: 13317,
            lastBuild: 15288,
            sentence: "An animal gives two or more columns to a level this export compares, and the version that wrote these R "
                + "scripts counted each column as an animal, so the gene lists they make can hold many false genes.",
            whatToDo: "Make a pseudobulk of one label at a time, export each with this version, and run its scripts again.",
            fixCommit: "36c663422"
        ),
        // Lane AFF4 row D, RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE (S1, RNX-adjudication). 224e7e981 (13317) wrote a bulk sample's
        // animal into `samples.tsv` and fitted no animal unless the design named it. Lane RNX's 7c5cdbd9b (17164) refuses it,
        // porting X1-7F's rule with the animal-in-design skip.
        AffectedResultRow(
            backlogID: "RNASEQ-BULK-EXPORT-NO-ANIMALS-RULE", kinds: [.rnaSeqBulkExportAnimalTwice], firstBuild: 13317,
            lastBuild: 15288,
            sentence: "An animal gives two or more columns to a level this export compares and animal is not in its design, so "
                + "the version that wrote these R scripts counted each column as an animal and the gene lists they make can "
                + "hold many false genes.",
            whatToDo: "Add animal to the design if you compare levels within each animal, or else use a result with one column of "
                + "each animal in each level you compare, such as one that holds one tissue or time point, then export again with "
                + "this version and run the new scripts.",
            fixCommit: "7c5cdbd9b"
        ),
        // Lane AFF9, ruling AFF9 items 2 and 3 (RREP). From 224e7e981 (13317), as row D, the scripts let every column into
        // the estimate of the noise, so an animal's repeated columns in a level no contrast compares gave false genes, until
        // lane RREP's 87f791ec3. Rows A and D read compared levels only, so this kind is named where neither is.
        AffectedResultRow(
            backlogID: "RNASEQ-EXPORT-REPEATED-COLUMNS-UNCOMPARED-LEVEL", kinds: [.rnaSeqExportAnimalTwiceOtherLevel],
            firstBuild: 13317, lastBuild: 15288,
            sentence: "An animal gives two or more columns to a level that no comparison of this export names, and the version "
                + "that wrote these R scripts let those columns into its estimate of the noise, so the gene lists they make can "
                + "hold many false genes.",
            whatToDo: "Use a result with one column of each animal in each level of the factor you compare, such as one tissue or "
                + "time point, then export again with this version and run the new scripts.",
            fixCommit: "87f791ec3"
        ),
        // Lane ANIMAL, ruling o182 BIO-UNDER-RATED section 9 (S1). From 224e7e981 (13317) a bulk export wrote the sheet's donor,
        // subject or individual column into `samples.tsv`, and no build up to Stable 2026.11.27 (18228) read the animal from it
        // when animal was blank, until 50596be36. Rows A and D and the uncompared-level row read the animal column only, so no
        // export shows two of these sentences.
        AffectedResultRow(
            backlogID: "RNASEQ-BULK-ANIMAL-IN-OTHER-COLUMN", kinds: [.rnaSeqBulkExportAnimalInOtherColumn],
            firstBuild: 13317, lastBuild: 18228,
            sentence: "This export's sample sheet left animal blank and kept each animal under donor, subject or individual, "
                + "where one animal gives two or more columns to a level of a factor the export tests, so the version that "
                + "wrote these R scripts counted each column as an animal, their p values run too low and the gene lists they "
                + "make can hold many false genes.",
            whatToDo: "Export again with this version, which reads the animal from that column and says what to change, then "
                + "run the new scripts.",
            fixCommit: "50596be36"
        ),
        // Lane AFF4, ruling BIO-C rows 1 to 3 (lanes R1 and R3). The record names the comparison from 224e7e981 (13317), and
        // no tag holds a fix. Row 3 holds four rare cases in one "If" sentence, as AFF3 held W8-1's four.
        AffectedResultRow(
            backlogID: "RNASEQ-EXPORT-COMBAT-SEQ-MODEL", kinds: [.rnaSeqExportComBatSeq], firstBuild: 13317, lastBuild: 15288,
            sentence: "This export set batch correction to ComBat-seq, and the version that wrote its R scripts shielded only the "
                + "last design column from that step and then left the batch out of the model, so their p values run too low "
                + "and a comparison of another column can lose most of its genes.",
            whatToDo: "Export the result again with this version and run the new scripts.",
            fixCommit: "0c6347b1c"
        ),
        AffectedResultRow(
            backlogID: "RNASEQ-EXPORT-FILTER-LAST-TERM", kinds: [.rnaSeqExportFilterOnLastTerm], firstBuild: 13317,
            lastBuild: 15288,
            sentence: "A contrast of this export tests a column that is not the last design column and has a smaller group than "
                + "that column, and the version that wrote its R scripts filtered genes on the last column, so genes changed "
                + "only in that smaller group could be missing from the edgeR, limma voom and dream tables.",
            whatToDo: "Export the result again with this version and run the new edgeR, limma and dream script.",
            fixCommit: "2a123290d"
        ),
        AffectedResultRow(
            backlogID: "RNASEQ-EXPORT-R-NAME-EDGES", kinds: [.rnaSeqExportNameEdges], firstBuild: 13317, lastBuild: 15288,
            sentence: "If two design columns join with their levels into one name, such as a with bc and ab with c, two contrasts "
                + "differ only in capital letters, sva ran on a sheet with a column named like SV1, or gene ids start with 0, "
                + "the version that wrote these R scripts could put one comparison's numbers under another's name or give genes "
                + "a wrong id.",
            whatToDo: "Export the result again with this version and run the new scripts.",
            fixCommit: "b6df64113"
        ),
        // Lane AFF4, ruling BIO-A row B (W8-7). The name rule counted a broader hit with no tax ID as containment both ways
        // until b0271d80f (15534, in no tag). It is a badge row, so ``blastBadgeRowIDs`` hides it where no verdict is saved.
        AffectedResultRow(
            backlogID: "BLAST-NOTAXID-CONTAINMENT", kinds: [.naoMgs, .esViritu, .taxTriage, .nvd, .kraken2], firstBuild: nil,
            lastBuild: 15288,
            sentence: "A Verify with BLAST… badge that an earlier version saved on this result could count a read as supporting "
                + "when its best match had no tax ID and named a broader group than the row, such as Rotavirus on a Rotavirus A row.",
            whatToDo: "Run Verify with BLAST… again on any row that read Supported or Mixed.",
            fixCommit: "b0271d80f"
        ),
        // Lane AFF5, ruling PA2 item 4. 4b37d5d59 (54) split an attached BED file only at "\n", which never matches the one
        // Character "\r\n", until lane PA2's 0c667ccef. A record cannot tell the line ends, so the kind is named only where a
        // track attached from a BED file holds a carriage return (``attachedABEDTrackStoredAsOneLine(_:)``).
        AffectedResultRow(
            backlogID: "ANNOTATION-BED-CRLF-ONE-LINE", kinds: [.annotationBEDTrackOneLine], firstBuild: 54, lastBuild: 15288,
            sentence: "A BED file attached to this reference had Windows or old Mac line ends, and the version that attached it "
                + "read the file as one line, so its track may hold only the first feature, often with a wrong name or strand.",
            whatToDo: "Remove that track and attach the BED file again with this version, which keeps every feature.",
            fixCommit: "0c667ccef"
        ),
        // Lane AFF5, ruling SV3 Q5. The app's sample metadata import counted a refused update as not updated and committed, so
        // it could keep part of a file or none of it while the bundle's record listed it, until lane SV3's ac7e95a78. A record
        // cannot tell, so the kind is named wherever the app's import step is, read at that step's build
        // (``madeTheAppsSampleMetadataImportAtAnAffectedBuild(_:)``). The first build is not measured, so it is nil.
        AffectedResultRow(
            backlogID: "VARIANT-METADATA-IMPORT-COMMIT-IGNORED", kinds: [.variantSampleMetadataImport], firstBuild: nil,
            lastBuild: 15288,
            sentence: "A sample metadata import made in the app by an earlier version could save part of the file or none of it "
                + "while this record lists it as imported.",
            whatToDo: "Check the imported columns in the Inspector's Samples section against the file, and import the file again "
                + "if any value is missing.",
            fixCommit: "ac7e95a78"
        ),
        // Lane AFF9, ruling AFF9 items 4 and 5 (VDCNT). From 073615a3b (8614) `lungfish-cli variants delete` kept a track's
        // manifest `variant_count`, while the app's delete recounted it, until lane VDCNT's 96fe4f04e. The 2026.11.23 delete
        // wrote its own record, which names the build, and the kind is named where a recount differs
        // (``heldAStaleVariantCount(_:)``).
        AffectedResultRow(
            backlogID: "VARIANTS-DELETE-STALE-COUNT", kinds: [.variantDeletionStaleCount], firstBuild: 8614, lastBuild: 15288,
            sentence: "The variant count stored with this bundle is not the number of variants it holds, because an earlier "
                + "version kept the old count after a deletion with lungfish-cli, so the count shown here and by lungfish-cli "
                + "bundle info is wrong.",
            whatToDo: "Use the count the Variants tab shows, which counts the variants the bundle holds.",
            fixCommit: "96fe4f04e"
        ),
        // Lane AFF9, ruling VCFGZ items 4 and 5 and Q5. From 09f25cd62 (43) `bundle create` counted a variant file as UTF-8
        // text, so a gzipped VCF stored 0 over a full database, until the lane's fix. The kind is named where a `bundle create`
        // record names such a file and a track stores 0 over one or more rows (``storedZeroForAGzippedVCF(_:bundle:)``).
        AffectedResultRow(
            backlogID: "VCF-GZ-BUNDLE-CREATE-ZERO-COUNT", kinds: [.bundleCreateGzipVariantZeroCount], firstBuild: 43,
            lastBuild: 15288,
            sentence: "The version that made this bundle stored a variant count of 0 for a track it read from a gzipped VCF, so "
                + "lungfish-cli bundle info shows 0 and the Inspector shows no count, though the track holds all its variants.",
            whatToDo: "Use the count the Variants tab shows, which counts the variants the track holds, or make the bundle again "
                + "with this version.",
            fixCommit: "040c327c7"
        ),
        // Lane AFF6, review CRLF2 row A (PRIMER-IMPORT-CRLF-COUNT). From 1806 a primer scheme import counted its BED file's
        // lines at "\n" only, which never matches the one Character "\r\n" or a lone "\r", until lane CRLF2's a8f49f835. The
        // import copied the file whole, so the kind is named where a recount differs (``recordedTooFewPrimers(_:bundle:)``).
        AffectedResultRow(
            backlogID: "PRIMER-IMPORT-CRLF-COUNT", kinds: [.primerSchemeImportCounts], firstBuild: 1806, lastBuild: 15288,
            sentence: "The version that imported this primer scheme read its BED file, saved on Windows or with old Mac line "
                + "ends, as one line, so the primer and amplicon counts shown here are too low.",
            whatToDo: "The scheme's BED file is complete, so import it again with this version, which counts every primer.",
            fixCommit: "a8f49f835"
        ),
        // Lane AFF6, reviews CRLF2 row C and PIV (VIRALRECON-PRIMER-BED-CR, from PRIMER-BED-CR-IVAR, PRIMER-REWRITE-CRLF-FIRST-LINE
        // and VIRALRECON-PRIMER-FASTA-CRLF). From 1618 a Viral Recon run staged its scheme's BED file with a lone CR kept, so
        // iVar read one primer, and a CRLF file renamed for another accession, or cut into a primer FASTA, gave one primer, until
        // lane CRLF2's d51dfe25c and 3be48168e and lane PIV's 1199cbc64. The kind is a narrower ``AffectedResultKind/viralRecon``
        // named where the staged copy holds a carriage return or is gone (``stagedAPrimerBEDWithACarriageReturn(_:)``).
        AffectedResultRow(
            backlogID: "VIRALRECON-PRIMER-BED-CR", kinds: [.viralReconPrimerBEDWithCR], firstBuild: 1618, lastBuild: 15288,
            sentence: "If this run's primer scheme came from a BED file saved with old Mac line ends, the version that ran it had "
                + "Viral Recon trim only the first primer, and a BED file saved on Windows could do the same or give Viral Recon "
                + "a primer FASTA with only the first primer, so the other primers stayed on the reads behind the variant calls, "
                + "the consensus or the assembly.",
            whatToDo: "If so, run Viral Recon again with this version, which passes every primer.",
            fixCommit: "1199cbc64"
        ),
        // L6 fix review BIO SF2 (PRIMER-BED-CR-IVAR on the command path). The row above ends at 15288, but `lungfish
        // workflow run nf-core/viralrecon` gave iVar a caller's BED with lone CR ends as it was until the L6 second fix
        // round's d1909560f (18581). Its record names the caller's file, so ``stagedAPrimerBEDWithACarriageReturn(_:)``
        // reads any primer BED input for a lone CR, and the row keeps to such a record (``isRuledOut(_:by:)``).
        AffectedResultRow(
            backlogID: "VIRALRECON-PRIMER-BED-CR-CLI", kinds: [.viralReconPrimerBEDWithCR], firstBuild: 15289, lastBuild: 18532,
            sentence: "This run's primer BED file has old Mac line ends, and the lungfish command that ran it gave the file to "
                + "iVar as it was, so iVar trimmed only the first primer and left the others on the reads, with no warning.",
            whatToDo: "Run Viral Recon again with this version.",
            fixCommit: "d1909560f"
        ),
        // Lane AFF7 row B, lane EMS row 1 (ruling BIO-D Q3, narrowed by review EMS section 6). From bb4d1bba8 (121) a feature
        // whose parts lie on both strands took its flanks at the edges of its box, until lane EMS's d7489ea65. The record names
        // no part's strand, so the kind holds a flanked feature of several parts (``tookAFlankOnAFeatureOfSeveralParts(_:)``).
        AffectedResultRow(
            backlogID: "EXTRACT-MIXED-STRAND-FLANKS-PLUS", kinds: [.sequenceExtractionMixedStrandFlanks], firstBuild: 121,
            lastBuild: 15288,
            sentence: "If this bundle holds a feature whose parts lie on both strands, taken with a 5' or 3' flank, the version "
                + "that made it could add flank bases from the wrong side or leave them out with no warning.",
            whatToDo: "Extract the feature again with this version, with both flanks set to 0, or extract each part on its own "
                + "with its flanks.",
            fixCommit: "d7489ea65"
        ),
        // Lane AFF7 row C, lane W3B-3 (ruling BIO-D Q5, matcher and what-to-do from review W3B-3). From 8f60dd82c (14503) a
        // plan wrote a barcode with no second index with another barcode's first index kept in its 3' cell, until lane W3B-3's
        // 2bd87c23f. The record shows it only when that barcode was a sample of the plan too
        // (``aPlanRowsSecondIndexIsAnotherRowsFirst(_:recordFolder:)``). The common case is a known issue of the notes.
        AffectedResultRow(
            backlogID: "DEMUX-NO-I5-STALE-3PRIME-CELL-OTHER-FIRST-INDEX", kinds: [.fastqDemultiplexPlanStaleThreePrimeCell],
            firstBuild: 14503, lastBuild: 15288,
            sentence: "If a barcode of this run with no second index kept another barcode's first index in its 3' cell, the "
                + "version that ran it searched that sample on a pair of indexes almost no read carries, so the sample can hold "
                + "almost none of its reads.",
            whatToDo: "If so, type the second index that sample's reads carry in that cell, or give the barcode that second index "
                + "in the kit, then run Demultiplex Barcodes again with this version and redo what was made from that sample's "
                + "files.",
            fixCommit: "2bd87c23f"
        ),
        // Lane AFF7 row D, lane W3C-2 row 1 (ruling BIO-D Q6, kind narrowed and words from review W3C-2). From 4de448dfa (354)
        // `fastq demultiplex` with no `--overlap` searched every kit at 3, until lane W3C-2's ea7c7a893 moved ONT kits other
        // than Fluidigm Access Array to the platform's overlap. The `overlap` option names the overlap that ran
        // (``searchedAnONTKitAtTheOverlapOf3(_:recordFolder:)``).
        AffectedResultRow(
            backlogID: "DEMUX-CLI-OVERLAP-DEFAULT-VS-DIALOG", kinds: [.fastqDemultiplexONTOverlapThree], firstBuild: 354,
            lastBuild: 15288,
            sentence: "If this run used an ONT kit and did not set Min Overlap, the version that ran it searched barcodes at an "
                + "overlap of 3 bases, so reads with a chance 3-base match could be put in a sample, most often into the kit's "
                + "first barcode.",
            whatToDo: "If so, run Demultiplex Barcodes again with this version, which searches at the kit's own overlap, and redo "
                + "what was made from its sample files.",
            fixCommit: "ea7c7a893"
        ),
        // Lane AFF7 row E, review EMS N2 (`meeting/DECISION-N.md`). From bb4d1bba8 (121), as row B, a one-strand feature whose
        // parts go back along its strand, joined and flanked, took its flanks at the edges of its box, until lane EMS's
        // ae578972c. The command keeps the stored part order (``tookAFlankOnAFeatureWhosePartsGoBack(_:)``).
        AffectedResultRow(
            backlogID: "EXTRACT-OUT-OF-ORDER-FLANKS-BOX", kinds: [.sequenceExtractionOutOfOrderFlanks], firstBuild: 121,
            lastBuild: 15288,
            sentence: "If this bundle holds a feature whose parts go back along its strand, taken with a 5' or 3' flank, the "
                + "version that made it took the flank from the edge of the box around all the parts, not from the feature's "
                + "own end, so the flank bases could be wrong.",
            whatToDo: "Extract the feature again with this version, which refuses flanks on such a feature, so set both flanks "
                + "to 0 or extract each part on its own with its flanks.",
            fixCommit: "ae578972c"
        ),
        // Lane AFF7 row F, review EMS N1 (`meeting/DECISION-N.md`). From 3194c5a07 (9104) the app's New Bundle passed a
        // feature's parts with one `--strand`, so a feature whose parts lie on both strands came back on one strand, until lane
        // EMS's dec0c1e22. The record names no part's strand (``madeANewBundleOfAFeatureOfSeveralParts(_:)``), so "If".
        AffectedResultRow(
            backlogID: "NEW-BUNDLE-MIXED-STRAND-PARTS-ONE-STRAND", kinds: [.sequenceExtractionNewBundleParts],
            firstBuild: 9104, lastBuild: 15288,
            sentence: "If this bundle came from New Bundle on a feature whose parts lie on both strands, the version that made "
                + "it put every part on one strand, so some parts hold the wrong bases.",
            whatToDo: "Make the bundle again with this version, which refuses such a feature, and extract each part on its own "
                + "instead.",
            fixCommit: "dec0c1e22"
        ),
        // Lane LKRS, ruling PRB5-D and panel P5 P1. From 29eb6b299 (2214) `lungfish genotype export-labkey` summed the reads of
        // every call of the sample, at every locus, whose genotype string held the haplotype name, so on real data
        // `reads_supporting` read 0 or added other loci's reads, until lane LKRS's 2d979e69e. Every such export holds it.
        AffectedResultRow(
            backlogID: "LABKEY-READS-SUPPORTING-SUBSTRING", kinds: [.genotypeLabKeyExport], firstBuild: 2214, lastBuild: 15288,
            sentence: "The reads_supporting column of haplotype_calls.csv in this export is wrong, since the version that wrote it "
                + "added reads from other loci or wrote 0 when the definition's haplotype names differ from the reference "
                + "headers, though the called haplotypes are right.",
            whatToDo: "Export again with this version.",
            fixCommit: "2d979e69e"
        ),
    ]

    /// Whether an extraction bundle's command is the app's New Bundle of a feature of several parts: the feature as the one
    /// word `--feature-name=x` the app writes (`SequenceExtractionPipeline.regionAndFeatureArguments`) and a region word with
    /// a comma (NEW-BUNDLE-MIXED-STRAND-PARTS-ONE-STRAND). A typed `--feature-name=x` reads the same. A typed `--feature-name x`
    /// gives every part one `--strand`, and the window's own route keeps no parts.
    static func madeANewBundleOfAFeatureOfSeveralParts(_ envelope: ProvenanceEnvelope) -> Bool {
        envelope.argv.contains { $0.hasPrefix("--feature-name=") } && extractionRegionWord(envelope.argv)?.contains(",") == true
    }

    /// Whether an extraction bundle's command names a feature, Concatenate Exons, a flank above 0 and a region word whose parts
    /// go back along the strand the command read (EXTRACT-OUT-OF-ORDER-FLANKS-BOX): parts not in ascending order, and with a
    /// minus `--strand` also not in descending order. The command rebuilds a minus feature listed in ascending order in the
    /// usual order, so a two-part minus feature never holds the kind, while three parts such as `30-40,10-20,40-50` can.
    static func tookAFlankOnAFeatureWhosePartsGoBack(_ envelope: ProvenanceEnvelope) -> Bool {
        let argv = envelope.argv
        let flanked = extractionArgumentValues(of: ["--flank", "--flank-5", "--flank-3"], in: argv).contains { (Int($0) ?? 0) > 0 }
        guard flanked, askedForJoinedExons(envelope), !extractionArgumentValues(of: ["--feature-name"], in: argv).isEmpty,
              let region = extractionRegionWord(argv), let colon = region.lastIndex(of: ":") else { return false }
        let starts = region[region.index(after: colon)...].split(separator: ",").map { Int($0.prefix { $0 != "-" }) ?? 0 }
        // Parts not ascending keep their listed order (`SequenceAnnotation.isOriginSpanning`). On a minus feature they go back
        // when a later part starts after an earlier one, as the fix tests (review EMS-N section 6).
        guard zip(starts, starts.dropFirst()).contains(where: { $1 < $0 }) else { return false }
        guard extractionArgumentValues(of: ["--strand"], in: argv).contains("-") else { return true }
        return zip(starts, starts.dropFirst()).contains { $1 > $0 }
    }

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt run that no plan started, of an ONT kit other than Fluidigm
    /// Access Array, at the overlap of 3 with no `--overlap` in its command, which this version searches at the platform's
    /// overlap (DEMUX-CLI-OVERLAP-DEFAULT-VS-DIALOG, review W3C-2 SF2). Older commands left out `--overlap 3`, so a command
    /// that holds `--overlap` set it. A plan passes its own overlap. It reads a definition with `recordFolder`.
    static func searchedAnONTKitAtTheOverlapOf3(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        if let overlap = options["overlap"], overlap != .integer(3) { return false }
        guard !aDemuxPlanStartedTheRun(envelope),
              !envelope.argv.contains(where: { $0 == "--overlap" || $0.hasPrefix("--overlap=") }) else { return false }
        let builtIn = ["resolvedKit", "kit"].lazy.compactMap { key -> BarcodeKitDefinition? in
            guard case .string(let id)? = options[key] else { return nil }
            return BarcodeKitRegistry.kit(byID: id)
        }.first
        guard let kit = builtIn ?? recordedCustomKit(options, recordFolder: recordFolder) else { return false }
        return kit.platform == .oxfordNanopore && kit.kitType != .fluidigmAccessArray
    }

    /// Whether a run that Demultiplex… of the Demux tab started, with any engine but Exact Bare Barcode, read a definition in
    /// which one row's second index is another row's first index (DEMUX-NO-I5-STALE-3PRIME-CELL-OTHER-FIRST-INDEX, review
    /// W3B-3). The plan names samples and writes a second index on every row, so a stale 3' cell shows only when the other
    /// barcode was a sample of the plan too. It reads the definition with `recordFolder` (``recordedCustomKit(_:recordFolder:)``).
    static func aPlanRowsSecondIndexIsAnotherRowsFirst(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        guard aDemuxPlanStartedTheRun(envelope), options["engine"] != .string(DemultiplexEngine.exactBareBarcode.rawValue),
              let rows = recordedCustomKit(options, recordFolder: recordFolder)?.barcodes else { return false }
        return rows.indices.contains { row in
            guard let second = rows[row].i5Sequence?.uppercased(), !second.isEmpty else { return false }
            return rows.indices.contains { $0 != row && rows[$0].i7Sequence.uppercased() == second }
        }
    }

    /// The values an extraction's command gives the options `flags`, as `--flag value` or as one word `--flag=value`.
    static func extractionArgumentValues(of flags: [String], in argv: [String]) -> [String] {
        argv.indices.compactMap { index in
            if flags.contains(argv[index]) { return index + 1 < argv.count ? argv[index + 1] : nil }
            return flags.first { argv[index].hasPrefix($0 + "=") }.map { String(argv[index].dropFirst($0.count + 1)) }
        }
    }

    /// The region word of an extraction's command, the word after the input path that follows `extract sequence`, as
    /// `SequenceExtractionPipeline.cliArguments` writes it, its parts joined by commas. The window's route has none.
    static func extractionRegionWord(_ argv: [String]) -> String? {
        guard let at = zip(argv, argv.dropFirst()).enumerated().first(where: { $0.element == ("extract", "sequence") })?.offset,
              argv.count > at + 3, !argv[at + 2].hasPrefix("-"), !argv[at + 3].hasPrefix("-") else { return nil }
        return argv[at + 3]
    }

    /// Whether an extraction bundle's record names a flank above 0 (the options `flank`, `flank5` or `flank3`, or `--flank`,
    /// `--flank-5` or `--flank-3` in its command), a feature (`--feature-name x`, or the app's one word `--feature-name=x`)
    /// and a region word of more than one part (EXTRACT-MIXED-STRAND-FLANKS-PLUS). A region or a feature of one part has one
    /// strand. The window's own route records neither parts nor flanks, so it never holds the kind.
    static func tookAFlankOnAFeatureOfSeveralParts(_ envelope: ProvenanceEnvelope) -> Bool {
        let argv = envelope.argv
        let options = ["flank", "flank5", "flank3"].compactMap { key -> Int? in
            if case .integer(let value)? = envelope.options.explicit[key] ?? envelope.options.resolvedDefaults[key] { return value }
            return nil
        }
        let flanked = (options + extractionArgumentValues(of: ["--flank", "--flank-5", "--flank-3"], in: argv).compactMap { Int($0) })
            .contains { $0 > 0 }
        return flanked && !extractionArgumentValues(of: ["--feature-name"], in: argv).isEmpty
            && extractionRegionWord(argv)?.contains(",") == true
    }

    /// Whether a Viral Recon record names as an input the primer BED file the run staged at `primers/primers.bed`
    /// (`ViralReconPrimerStager.swift:36-37`, slot `primer_bed`), and that copy holds a carriage return or no longer exists.
    /// A record that names no staged primer BED gives no, unless it names another primer BED input with a lone CR, as a
    /// caller of `lungfish workflow run nf-core/viralrecon` gave it (``namedAPrimerBEDWithALoneCarriageReturn(_:)``).
    static func stagedAPrimerBEDWithACarriageReturn(_ envelope: ProvenanceEnvelope) -> Bool {
        if namedAPrimerBEDWithALoneCarriageReturn(envelope) { return true }
        guard let staged = envelope.files.first(where: { $0.role == .input && $0.path.hasSuffix("/primers/primers.bed") }) else {
            return false
        }
        guard let bytes = FileManager.default.contents(atPath: staged.path) else { return true }
        return bytes.contains(0x0D)
    }

    /// Whether a Viral Recon record names a primer BED input that holds a CR byte no LF byte follows, which iVar reads as
    /// one primer (PRIMER-BED-CR-IVAR). A CRLF file is read line by line, and a file that is gone gives no.
    static func namedAPrimerBEDWithALoneCarriageReturn(_ envelope: ProvenanceEnvelope) -> Bool {
        envelope.files.contains {
            $0.role == .input && ($0.format == .bed || $0.path.hasSuffix(".bed"))
                && PrimerSchemeResolver.hasLoneCarriageReturn(URL(fileURLWithPath: $0.path))
        }
    }

    /// Whether the primer scheme bundle at `bundle`, whose record `envelope` is one of the two primer scheme imports, records
    /// fewer primers than a recount of its own `primers.bed` gives. A build up to 15288 read a BED file with CRLF or
    /// lone CR line ends as one line (PRIMER-IMPORT-CRLF-COUNT). A file of one primer line or with LF ends recounts equal,
    /// and a designed scheme, whose BED file LGE writes with LF ends, is never read. It reads the manifest and the file only.
    public static func recordedTooFewPrimers(_ envelope: ProvenanceEnvelope, bundle: URL) -> Bool {
        let root = envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard root == RecordName.primersImport || root == RecordName.importCenterPrimerSchemeImport,
              let scheme = try? PrimerSchemeBundle.load(from: bundle),
              let counts = try? PrimerSchemeImportService.parseCounts(bedURL: scheme.bedURL) else { return false }
        return counts.primerCount > scheme.manifest.primerCount
    }

    /// The kinds a reference bundle names in the Inspector (`ProvenanceInspectorViewModel+Affected.swift`, `.referenceBundle`).
    /// Beside each, ``narrowerKinds(of:beside:recordFolder:)`` names the two kinds of lane AFF5 and that of lane AFF9 that the
    /// bundle holds.
    static let referenceBundleKinds: Set<AffectedResultKind> = [
        .sequenceExtractionBundle, .annotationTrackImport, .geneiousReferenceImport, .annotationBEDTrackOneLine,
        .annotationBEDBundleBuild, .genBankDownloadGFF3Track, .referenceBundleMergeWithAnnotations,
        .variantSampleMetadataImport, .variantDeletionStaleCount, .bundleCreateGzipVariantZeroCount,
        .contigsBundleNamedLikeASequence,
    ]

    /// Whether `envelope`, whose root or a step is `lungfish bundle create` or `NativeBundleBuilder.build`, names a `.vcf.gz`
    /// or `.vcf.bgz` file in its argv or inputs, and the reference bundle at `bundle` holds a variant track that stores
    /// `variant_count` 0 over a database, opened read only, of one or more rows (VCF-GZ-BUNDLE-CREATE-ZERO-COUNT, ruling VCFGZ
    /// Q5). From 1757 (da2e78671) `bundle create` writes its own record over the builder's, root and step `lungfish bundle
    /// create`. The builder's own root (from 1769, d164c5f7a) stays where that write did not happen.
    public static func storedZeroForAGzippedVCF(_ envelope: ProvenanceEnvelope, bundle: URL) -> Bool {
        let names = [RecordName.bundleCreate, RecordName.nativeBundleBuild]
        let steps = envelope.steps.filter { names.contains($0.toolName) }
        guard names.contains(envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines)) || !steps.isEmpty else {
            return false
        }
        let named = envelope.argv + envelope.files.map(\.path) + steps.flatMap { $0.argv + $0.inputs.map(\.path) }
        guard named.contains(where: { path in [".vcf.gz", ".vcf.bgz"].contains { path.lowercased().hasSuffix($0) } }),
              let manifest = try? BundleManifest.load(from: bundle) else { return false }
        return manifest.variants.contains { track in
            guard track.variantCount == 0, let path = track.databasePath else { return false }
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open_v2(bundle.appendingPathComponent(path).path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                return false
            }
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM variants", -1, &statement, nil) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_ROW else { return false }
            return sqlite3_column_int64(statement, 0) > 0
        }
    }

    /// The words after the app's tool name in the argv of its sample metadata import, from the Inspector or the menu
    /// (`VariantSampleMetadataImportService.swift:184-191`). The command line records `variants import-sample-metadata`.
    static let appSampleMetadataImportWords = ["variant-sample-metadata", "import"]

    /// Whether `envelope` holds a sample metadata import step the app made at a build VARIANT-METADATA-IMPORT-COMMIT-IGNORED
    /// may hold. The step joins a standing record as its last step with the build of its own run
    /// (`SampleMetadataImportRecordJoin.swift:68`), so that build is read, and a step whose build has no number names none. A
    /// step with no build of its own, as on the import's own record, reads the record's builds (``builds(of:)``).
    public static func madeTheAppsSampleMetadataImportAtAnAffectedBuild(_ envelope: ProvenanceEnvelope) -> Bool {
        guard let row = rows.first(where: { $0.backlogID == "VARIANT-METADATA-IMPORT-COMMIT-IGNORED" }) else { return false }
        return envelope.steps.contains { step in
            guard Array(step.argv.dropFirst().prefix(2)) == appSampleMetadataImportWords else { return false }
            let stepBuilds: ClosedRange<Int>?
            if let own = step.runtimeIdentity?.appVersion {
                stepBuilds = packagedBuild(in: own).map { $0...$0 }
            } else {
                stepBuilds = AffectedResults.builds(of: envelope)
            }
            guard let stepBuilds else { return false }
            return row.mayHold(build: stepBuilds.lowerBound) && row.mayHold(build: stepBuilds.upperBound)
        }
    }

    /// Whether the reference bundle at `bundle` holds a track attached from a BED file, whose manifest `source` names a
    /// `.bed` file, with a carriage return in a text column of its database. A build up to 15288 read a file with CRLF or
    /// lone CR line ends as one line, so its first row kept the line end: in `name` for BED4, `strand` for BED5 to BED11,
    /// `block_starts` for BED12, `type` and `attributes` for BED13 and BED14, and `chromosome` after a `track` line (ruling
    /// PA2 item 4, its SQL). An LF file cannot put one there. Each database is opened read only, and a manifest or database
    /// that cannot be read holds none.
    public static func attachedABEDTrackStoredAsOneLine(_ bundle: URL) -> Bool {
        guard let manifest = try? BundleManifest.load(from: bundle) else { return false }
        return manifest.annotations.contains { track in
            guard let source = track.source, let path = track.databasePath,
                  ReferenceBundleImportService.normalizedExtension(for: URL(fileURLWithPath: source)) == "bed" else { return false }
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open_v2(bundle.appendingPathComponent(path).path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                return false
            }
            let sql = "SELECT 1 FROM annotations WHERE instr(chromosome || name || type || strand || ifnull(attributes, '') "
                + "|| ifnull(block_sizes, '') || ifnull(block_starts, ''), char(13)) > 0 LIMIT 1"
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return false }
            return sqlite3_step(statement) == SQLITE_ROW
        }
    }

    /// Whether the reference bundle at `bundle` holds a variant track whose manifest `variant_count` exceeds the rows of
    /// its database's `variants` table, the count the Variants tab and a delete of a fixed build read
    /// (`VariantDatabase.totalCount()`). A build up to 15288 kept the count after `lungfish-cli variants delete`
    /// (VARIANTS-DELETE-STALE-COUNT). Each database is opened read only, and a track with no count or database, or a manifest
    /// or database that cannot be read, holds none.
    /// A count below the rows is no delete's, such as the 0 `NativeBundleBuilder` stored for a .vcf.gz (`countVariantsInVCF`).
    public static func heldAStaleVariantCount(_ bundle: URL) -> Bool {
        guard let manifest = try? BundleManifest.load(from: bundle) else { return false }
        return manifest.variants.contains { track in
            guard let stored = track.variantCount, let path = track.databasePath else { return false }
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            guard sqlite3_open_v2(bundle.appendingPathComponent(path).path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                return false
            }
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM variants", -1, &statement, nil) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_ROW else { return false }
            return sqlite3_column_int64(statement, 0) < Int64(stored)
        }
    }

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
    /// whose barcodes hold an IUPAC letter other than N, or that cannot be read; dual or linked lines (no `ambiguousReadsEnds`) with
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
