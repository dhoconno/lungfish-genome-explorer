// AffectedResults+Sweep20261128.swift - The affected rows of the S1 fixes from the sweep of 2026-11-28 on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension AffectedResults.RecordName {
    /// A Geneious import, the record of its collection folder (`GeneiousImportCollectionService.swift:696`) and of each
    /// reference bundle it made, which the rehydrator names (`:98`, `ReferenceBundleImportProvenanceRehydrator.swift:83-86`).
    public static let geneiousImport = "Geneious Import"
}

extension AffectedResults {
    /// The rows of the S1 fixes from the sweep of 2026-11-28 on (lanes L11 and AFF), and the TaxTriage control row that
    /// Preview 2026.11.1 lacked. Stable 2026.11.21 (15190) lacks the nf-core fix, which Preview 2026.11.22 (15276) holds, and
    /// Preview 2026.11.23 (15288) lacks the Geneious and demux fixes.
    /// GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN has no row (L11 row 1, MOVE TO LEAVE), and TRANSLATION-FRAME-WINDOW-START
    /// moved a label and wrote no result, so it has none either.
    static let sweep20261128Rows: [AffectedResultRow] = [
        // 8ce9b923e (4367) staged a Viral Recon run's inputs under names that kept their case, so two names that differ only
        // in capital letters were one copy on a Mac volume (L8-BIO). A Viral Recon result takes its kind from its folder's
        // tool, so the row holds every such result, and its words start with "If" (L11 finding 1).
        AffectedResultRow(
            backlogID: "NFCORE-STAGED-COPY-CASE-ONLY-CLASH", kinds: [.viralRecon], firstBuild: 4367, lastBuild: 15190,
            sentence: "If two input files of this run had names that differ only in capital letters, such as ref.fasta "
                + "and REF.fasta, the version that ran it could give Viral Recon the contents of one file for both, "
                + "with no warning.",
            whatToDo: "If so, run Viral Recon again with this version, which keeps each file apart.",
            fixCommit: "d8f74d7f6"
        ),
        // 60f757373 (1695), the first build of v0.4.0-alpha.6, stored each feature read from a Geneious XML document one base
        // to the right (G1-BIO should-fix 1). Features of a binary sidecar were right, so the words say "can".
        AffectedResultRow(
            backlogID: "GENEIOUS-XML-INTERVAL-PLUS-ONE", kinds: [.geneiousReferenceImport], firstBuild: 1695,
            lastBuild: 15288,
            sentence: "Features imported from Geneious files with version 2026.11.23 or earlier can sit one base to the "
                + "right.",
            whatToDo: "Import the Geneious file again after updating.",
            fixCommit: "a96a4c86e"
        ),
        // c7e9e3bb3 (12523, lane TTNOTCHECKED, also TAXTRIAGE-SAMPLE-NAMES-OLD-RESULT) made such a control read Not checked,
        // first in Preview 2026.11.2. TAXTRIAGE-FAILED-CONTROL-READS-CLEAN ends at 12045, so Preview 2026.11.1 had no row
        // (AFFECTED-TABLE-BUILD-GAPS). BIO-a starts the row after 12045 and leaves unpublished candidates out.
        AffectedResultRow(
            backlogID: "TAXTRIAGE-CONTROL-PARTIAL-RESULT", kinds: [.taxTriage], firstBuild: 12046, lastBuild: 12518,
            sentence: "The version that made this result could show a TaxTriage negative control as clean when a step of it "
                + "was skipped, or when the pipeline gave its name to another sample, so the organism matrix and the batch "
                + "report could say No for contamination.",
            whatToDo: "Export the organism matrix, the results table and the batch report again with this version, which "
                + "says Not checked for such a control.",
            fixCommit: "c7e9e3bb3"
        ),
        // 4de448dfa (354), the first cutadapt demultiplexing, named each output after its barcode or sample, beside the output
        // unassigned (PROBE-S row 3). F1 refuses two samples whose output names a Mac disk takes for one, and a sample named
        // unassigned (22e0ba473). The record names the kit and no sample, so every demultiplexing kind holds the row, and its
        // words start with "If".
        AffectedResultRow(
            backlogID: "DEMUX-SHARED-NAME-CASE-FOLD",
            kinds: [
                .fastqDemultiplex, .fastqDemultiplexSaturatedKit, .fastqDemultiplexExactBareNames,
                .fastqDemultiplexDualSearchedAnywhere, .fastqDemultiplexDualOneEnd, .fastqDemultiplexDualFormSwap,
                .fastqDemultiplexSingleOffset, .fastqDemultiplexBuiltInDualOffset, .fastqDemultiplexSharedNameGzip,
            ],
            firstBuild: 354, lastBuild: 15288,
            sentence: "If two samples of this run had names that differ only in capital letters, spaces or symbols, such as "
                + "S1 and s1, or a sample was named unassigned, the version that ran it could keep one set of reads in the "
                + "shared file and lose the other with no warning.",
            whatToDo: "If so, rename one of the samples and run Demultiplex Barcodes again with this version.",
            fixCommit: "22e0ba473"
        ),
    ]

    /// Whether `envelope`, a `Geneious Import` record, is that of a reference bundle decoded from a Geneious document. That
    /// route names the document, a `.geneious` or `.xml` file (`GeneiousPackedSequenceExtractor.swift:110-112`), in
    /// `source_relative_path`. The route of a standalone reference names the reference file there, which was imported as it
    /// stood, and the collection folder's record names no file.
    static func decodedFromAGeneiousDocument(_ envelope: ProvenanceEnvelope) -> Bool {
        guard case .string(let path)? = envelope.options.explicit["source_relative_path"] else { return false }
        let ext = URL(fileURLWithPath: path.trimmingCharacters(in: .whitespacesAndNewlines)).pathExtension.lowercased()
        return ext == "geneious" || ext == "xml"
    }
}
