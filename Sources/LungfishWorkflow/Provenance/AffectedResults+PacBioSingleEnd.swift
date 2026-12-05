// AffectedResults+PacBioSingleEnd.swift - The affected row of a PacBio single-end kit searched anywhere in a read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension AffectedResults {
    /// Lane AFF11 row 1 (ruling HIFI-R item 10 and Q2). From 4de448dfa (354) to Preview 2026.11.24 (17377) Cutadapt searched
    /// the barcode of a PacBio single-end kit, M13 Universal Primers or a custom kit made on it, anywhere in a read. With
    /// long reads a chance match then put reads with no barcode in samples, some reads in the wrong sample, and trimmed the
    /// bases before the match. 81a7546cb searches such a kit only near the read ends. The record holds no read length, so
    /// the row shows on every such run (``searchedAPacBioSingleEndKitAnywhere(_:recordFolder:)``).
    static let pacBioSingleEndRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "HIFI-PACBIO-SINGLE-END-ANYWHERE", kinds: [.fastqDemultiplexPacBioSingleEndAnywhere], firstBuild: 354,
            lastBuild: 17377,
            sentence: "If this run used M13 Universal Primers or a custom single-end PacBio kit, the version that ran it took a "
                + "barcode found anywhere in a read, so with long reads such as PacBio HiFi some reads with no barcode could go "
                + "into samples, some reads could go into the wrong sample, and a read could lose the bases before a chance match.",
            whatToDo: "Run it again with 2026.11.25 or later.",
            fixCommit: "81a7546cb"
        ),
    ]

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt run of a PacBio single-end kit: the built-in kit that
    /// `resolvedKit` or `kit` names, else the definition the record kept (``recordedCustomKit(_:recordFolder:)``). Any
    /// overlap, and a run a plan started too (HIFI-PACBIO-SINGLE-END-ANYWHERE).
    static func searchedAPacBioSingleEndKitAnywhere(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
        let options = envelope.options.explicit
        if case .string(let engine)? = options["engine"], engine != "cutadapt" { return false }
        let builtIn = ["resolvedKit", "kit"].lazy.compactMap { key -> BarcodeKitDefinition? in
            guard case .string(let id)? = options[key] else { return nil }
            return BarcodeKitRegistry.kit(byID: id)
        }.first
        guard let kit = builtIn ?? recordedCustomKit(options, recordFolder: recordFolder) else { return false }
        return isAPacBioSingleEndKit(kit)
    }

    /// Whether `kit` is a PacBio kit of one barcode a read, which 81a7546cb searches near the read ends. A combinatorial or
    /// symmetric PacBio kit is not.
    static func isAPacBioSingleEndKit(_ kit: BarcodeKitDefinition) -> Bool {
        kit.platform == .pacbio && kit.pairingMode == .singleEnd
    }
}
