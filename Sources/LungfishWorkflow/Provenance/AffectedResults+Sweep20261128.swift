// AffectedResults+Sweep20261128.swift - The affected rows of the S1 fixes from the sweep of 2026-11-28 on
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension AffectedResults {
    /// The rows of the S1 fixes from the sweep of 2026-11-28 on (lanes L11 and AFF). Stable 2026.11.21 (15190) lacks the
    /// nf-core fix, which Preview 2026.11.22 (15276) holds. GENEIOUS-NAME-SPACE-ANNOTATIONS-UNSHOWN has no row (L11 row 1,
    /// MOVE TO LEAVE), and TRANSLATION-FRAME-WINDOW-START moved a label and wrote no result, so it has none either.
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
    ]
}
