// AffectedResults+AcrossOriginOrder.swift - The affected rows of GFF3 parts stored out of order across a circular origin (AFF1)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults.RecordName {
    /// The record of a GenBank download into a reference bundle (`GenBankDownloadBundleBuilder.swift:450`), which
    /// `lungfish fetch ncbi --bundle` writes too (`FetchNCBIBundle.swift:111`).
    public static let genBankDownload = "gui-genbank-download"
}

extension AffectedResults {
    /// The step of a GenBank download that builds the NCBI GFF3 track (`GenBankDownloadBundleBuilder.swift:223`).
    static let genBankDownloadGFF3Step = "AnnotationDatabase.createFromGFF3"

    /// Lane AFF1 item 1. From 01d4cd28b (build 18137) a GFF3 or GTF feature whose end ran past a circular record's length was
    /// stored across the origin, and up to Stable 2026.11.27 (18228) its row kept the line's parts in ascending order with no
    /// order text, so a transcript kept its intron and a CDS could lose its 5' phase or read its parts out of order. The fix
    /// is cb60b68d1 (build 18245). The annotation database does not rebuild on open, so a track an earlier build made keeps
    /// the fault. Build 18137 is the first that stored such an end. The attach and download routes stored it only from
    /// C-CLIP-ROUTES (ba05ea02b, build 18196), so builds 18137 to 18195 over-cover only unpublished candidates on those routes.
    /// A record shows neither the topology nor the features, so each sentence says "If". BIO-PROBES item 9: no one measured a
    /// phase-0 CDS from a GFF3 track across the origin, so the CDS row says the protein "can" be wrong.
    static let acrossOriginOrderRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "GFF3-MRNA-INTRON-ACROSS-ORIGIN-KEEPS-LINE-PARTS",
            kinds: [.annotationTrackImport, .genBankDownloadGFF3Track], firstBuild: 18137, lastBuild: 18228,
            sentence: "If this track came from a GFF3 or GTF file, or from NCBI with a GenBank download, on a circular sequence, "
                + "the version that made it kept the intron of a transcript that spans the origin inside that transcript, so "
                + "that transcript is drawn and extracted with its intron.",
            whatToDo: "Import the annotation file again with this version and remove the old track, or download the GenBank "
                + "record again.",
            fixCommit: "cb60b68d1"
        ),
        AffectedResultRow(
            backlogID: "GFF3-CDS-5PRIME-PHASE-ACROSS-ORIGIN-WRONG-PART",
            kinds: [.annotationTrackImport, .genBankDownloadGFF3Track], firstBuild: 18137, lastBuild: 18228,
            sentence: "If this track came from a GFF3 or GTF file, or from NCBI with a GenBank download, on a circular sequence, "
                + "the version that made it could read a CDS that spans the origin in the wrong frame or with its parts in the "
                + "wrong order, so the protein of that CDS can be wrong.",
            whatToDo: "Import the annotation file again with this version and remove the old track, or download the GenBank "
                + "record again.",
            fixCommit: "cb60b68d1"
        ),
    ]

    /// Whether `envelope` is the record of a GenBank download whose NCBI GFF3 conversion wrote its database: the root is
    /// ``RecordName/genBankDownload`` and a ``genBankDownloadGFF3Step`` step lists an output and exited 0 or recorded no
    /// status. A failed conversion writes no database and records exit 1 (`GenBankDownloadBundleBuilder.swift:221-226`,
    /// `:405`), and the BED fallback that then builds the track from the GenBank FEATURES stored neither row's fault.
    static func builtTheNCBIGFF3Track(_ envelope: ProvenanceEnvelope) -> Bool {
        guard envelope.workflowName.trimmingCharacters(in: .whitespacesAndNewlines) == RecordName.genBankDownload else {
            return false
        }
        return envelope.steps.contains { step in
            step.toolName == genBankDownloadGFF3Step && !step.outputs.isEmpty && (step.exitStatus ?? 0) == 0
        }
    }
}
