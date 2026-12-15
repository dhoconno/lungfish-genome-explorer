// AffectedResults+MovedRoot.swift - The affected row of a virtual sample rebuilt from another dataset's file (F4)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults {
    /// Bundle panel L8, F4 (L5 BIO item 5, review L8 BIO ruling 3, S1 latent). From 7e7d1631b9 (409), a virtual child
    /// whose recorded source no longer resolved was rebuilt from the first top-level bundle of the project that held a file
    /// of the source's name, with no check of its reads, and that bundle was saved as the child's source. Two chunked ONT
    /// runs both hold `chunks/run_0.fastq`, so a sample could be rebuilt empty or from another run, for good. 3f91ed5cb
    /// (the lane's 6c1b1a378e before the cherry-pick) takes a candidate only when it is the one such bundle and holds the
    /// child's reads. A demultiplexed sample is the virtual child a record names, so every kind of a demultiplexing record
    /// carries the row, and the sentence carries the condition. `lastBuild` is Preview 2026.12.2 (18532), the newest build
    /// ``publishedReleases`` holds, which also lacks the fix. The fix commit's build is the count on this branch (18591).
    static let movedRootRows: [AffectedResultRow] = [
        AffectedResultRow(
            backlogID: "FASTQ-MOVED-ROOT-OTHER-SAMPLE",
            kinds: [
                .fastqDemultiplex, .fastqDemultiplexSaturatedKit, .fastqDemultiplexExactBareNames,
                .fastqDemultiplexDualSearchedAnywhere, .fastqDemultiplexDualOneEnd, .fastqDemultiplexDualFormSwap,
                .fastqDemultiplexSingleOffset, .fastqDemultiplexBuiltInDualOffset, .fastqDemultiplexSharedNameGzip,
            ],
            firstBuild: 409, lastBuild: 18532,
            sentence: "If the dataset this run demultiplexed was later renamed, moved or deleted, an earlier version could take a "
                + "sample's reads from another dataset's file of the same name, with no warning, so the sample and what "
                + "was made from it can hold no reads or another dataset's reads.",
            whatToDo: "If it was, run Demultiplex Barcodes again on the dataset in this version, then redo what was made from its "
                + "sample files, such as mappings, assemblies and counts.",
            fixCommit: "3f91ed5cb"
        ),
    ]
}
