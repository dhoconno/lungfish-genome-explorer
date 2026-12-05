// AffectedResults+NaoMgsStream.swift - The affected rows of the two NAO-MGS stream faults (lane AFF10)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension AffectedResults {
    /// Lane AFF10 (ruling BIOQ Q2, lane W3D-2). Up to Preview 2026.11.24 (17377) the stream that imports a NAO-MGS results file
    /// (`NaoMgsDatabase+Create.swift`) took the second mate of a pair wrong in two ways, and each fix is a row. The cause of
    /// each is older than any build a row can name, so no row has a first build. The import's record names the build that
    /// wrote it (``AffectedResults/builds(of:)``), and the matcher reads the record and not the database, so each row holds
    /// the kind and the builds alone, as NAOMGS-DEDUP-READ-COUNT does. A narrower row for a result whose database shows no
    /// second-mate starts would need a new narrower kind and a database read, which ruling BIOQ Q2 allows only where a test
    /// can show it.
    static let naoMgsStreamRows: [AffectedResultRow] = [
        // W3D-2, ca9caec1c (build 17664). With a table that has query_seq_rev and no prim_align_ref_start_rev, the stream
        // counted each second mate as a hit though the file gave it no place, so hits read about double.
        AffectedResultRow(
            backlogID: "NAOMGS-STREAM-R2-NO-REV-START-DUPLICATE", kinds: [.naoMgs], firstBuild: nil, lastBuild: 17377,
            sentence: "The version that imported this result counted a second mate that the file gave no position, as in a "
                + "table with no prim_align_ref_start_rev column, so hits can read about double and PCR duplicates high.",
            whatToDo: "Import the original results file again, which makes a second result beside this one, then remove "
                + "this result.",
            fixCommit: "ca9caec1c"
        ),
        // W3D-2, cf06a7016 (build 17666). The stream took one identity and one score a row, from the first mate, and
        // added them once for each placed mate. A file derives its identity from the edit distance unless it gives pident,
        // so the shape is common, and every pair with both mates placed scored the second mate as the first (ruling BIOQ Q2).
        AffectedResultRow(
            backlogID: "NAOMGS-STREAM-MATE-SCORES-SHARED", kinds: [.naoMgs], firstBuild: nil, lastBuild: 17377,
            sentence: "The version that imported this result gave each second mate its first mate's identity and score, so "
                + "Avg Identity and Avg Bit Score can differ from the mates' own values and from lungfish-cli nao-mgs summary.",
            whatToDo: "Import the original results file again, which makes a second result beside this one, then remove "
                + "this result.",
            fixCommit: "cf06a7016"
        ),
    ]
}
