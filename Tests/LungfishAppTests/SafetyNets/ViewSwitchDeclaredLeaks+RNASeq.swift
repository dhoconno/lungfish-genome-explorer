// ViewSwitchDeclaredLeaks+RNASeq.swift - The declared switches to and from the RNA-seq result kind
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The RNA-seq result kind joined the matrix in lane RS-UI-KIND, appended after the mapping result, so its pairs come at
// the end of the walk (ViewSwitchKinds.eulerCircuit) and no earlier line moved. It is the matrix's first kind opened by
// the registered-bundle route (MainSplitViewController+SidebarKindRoute.swift), and it shows `genomics` alone and after
// every switch, since the surface sets the mode when a result is shown. The route now clears the document of a FASTA
// file or a Quick Look file, so the three pairs that held it (NET-DOCUMENT-STAYS) are no longer declared
// (RNASEQ-RESULT-SWITCH-LEAKS, X8-4). One pair still differs from the kind alone. The route keeps the Inspector's identity of the
// row so that a late notification of the row just left is refused, which the matrix cannot hand on to a FASTQ because it
// skips the sidebar's selection step (the Quick Look to FASTQ entry in ViewSwitchDeclaredLeaks+OtherKinds.swift says
// so), and the sidebar sets that identity first in the app. It carries the lines and the backlog ids of the same pair
// for the kinds before it. No line names another result's reads or numbers on screen.

extension ViewSwitchDeclaredLeaks {
    static let fromTheRNASeqKind: [DeclaredViewSwitchLeak] = [
        leak("RNA-seq", to: ["FASTQ"], "INSPECTOR-STALE, NET-PROVENANCE-STAYS", [
            "+ provenance: registeredBundle ../k23-rnaseq/RNASeq/two-sample.lungfishrnaseq",
            "- inspector: fastqStatistics",
            "- provenance: fastqBundle Reads/illumina-reads.lungfishfastq",
        ]),
    ]
}
