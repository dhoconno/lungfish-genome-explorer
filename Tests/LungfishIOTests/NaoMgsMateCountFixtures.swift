// NaoMgsMateCountFixtures.swift - The two three-pair NAO-MGS tables of ruling W3-BIO-A (NAO-MGS mate counts)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The tables `make_nao.py` wrote for ruling W3-BIO-A (`tmp-W3-BIO-A/nao/no_rev_start.tsv` and `with_rev_start.tsv`),
/// built here row for row. Each holds three pairs of one taxon on one genome. The first mate is 100 bases with edit
/// distance 0 and alignment score 200, starting at 100, 400 and 700. The second mate is 50 bases with edit distance 5
/// and alignment score 60. Neither table has `pident` or `bit_score`, so identity and score come from each mate.
enum NaoMgsMateCountFixtures {
    enum Table {
        /// v1-style: the second mates have sequences but no `prim_align_ref_start_rev` column.
        case noRevStart
        /// The same pairs with second-mate starts 250, 550 and 850.
        case withRevStart
    }

    static let taxId = 12345

    private static let firstMate = String(repeating: "ACGT", count: 25)
    private static let secondMate = String(repeating: "TTGCA", count: 10)

    static func text(_ table: Table) -> String {
        var header = [
            "sample", "seq_id", "aligner_taxid_lca", "prim_align_genome_id_all", "prim_align_ref_start", "query_seq",
            "query_qual", "query_len", "prim_align_edit_distance", "prim_align_best_alignment_score", "query_seq_rev",
            "query_qual_rev", "query_len_rev", "prim_align_edit_distance_rev", "prim_align_best_alignment_score_rev",
        ]
        if table == .withRevStart { header.append("prim_align_ref_start_rev") }
        let rows = [(100, 250), (400, 550), (700, 850)].enumerated().map { index, starts in
            var fields = [
                "S1", "read\(index)", String(taxId), "GENOME1", String(starts.0), firstMate,
                String(repeating: "I", count: 100), "100", "0", "200", secondMate,
                String(repeating: "I", count: 50), "50", "5", "60",
            ]
            if table == .withRevStart { fields.append(String(starts.1)) }
            return fields.joined(separator: "\t")
        }
        return ([header.joined(separator: "\t")] + rows).joined(separator: "\n") + "\n"
    }

    static func write(_ table: Table, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(table == .noRevStart ? "no_rev_start.tsv" : "with_rev_start.tsv")
        try text(table).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
