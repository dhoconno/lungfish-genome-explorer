// AffectedResults+PacBioOverlap.swift - The affected row of a PacBio demultiplexing run at the overlap of 3
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO

extension AffectedResults {
    /// Lane PBOV (ruling PRB5-A item 3, panel P5 row P4). From 4de448dfa (354) `fastq demultiplex` with no `--overlap`, and
    /// so the dialog with Min Overlap blank, searched every kit at 3, until lane PBOV's fix moved PacBio kits to the
    /// platform's overlap (a5e2c7e32). A PacBio kit that searches the whole construct then put reads with no barcode in samples, and
    /// with `--times 2` some reads in the wrong sample (``searchedAPacBioKitAtTheOverlapOf3(_:recordFolder:)``).
    static let pacBioOverlapRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "DEMUX-PACBIO-FULL-CONSTRUCT-OVERLAP-3", kinds: [.fastqDemultiplexPacBioOverlapThree], firstBuild: 354,
            lastBuild: 15288,
            sentence: "If this run used a PacBio kit that searches the whole barcode construct, such as M13 Universal Primers "
                + "or a custom single-end or symmetric PacBio kit, and did not set Min Overlap, the version that ran it searched "
                + "at 3 bases, so reads with no barcode could go into samples, and some reads could go into the wrong sample.",
            whatToDo: "Set Min Overlap to 12, or pass --overlap 12, and run it again.",
            fixCommit: "a5e2c7e32"
        ),
    ]

    /// Whether a `lungfish fastq demultiplex` record is a Cutadapt run that no plan started, of a PacBio kit that searches the
    /// whole construct, at the overlap of 3 with no `--overlap` in its command, which this version searches at the
    /// platform's overlap (DEMUX-PACBIO-FULL-CONSTRUCT-OVERLAP-3). It is the test of the ONT row
    /// (``searchedAnONTKitAtTheOverlapOf3(_:recordFolder:)``) with a filter for these PacBio kits, the ones PRB5-A measured.
    static func searchedAPacBioKitAtTheOverlapOf3(_ envelope: ProvenanceEnvelope, recordFolder: URL? = nil) -> Bool {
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
        return kit.platform == .pacbio && kit.searchesFullPlatformConstruct
    }
}
