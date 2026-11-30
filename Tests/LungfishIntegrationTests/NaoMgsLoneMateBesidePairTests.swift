// NaoMgsLoneMateBesidePairTests.swift - A lone mate in a pair's place is a duplicate (NAOMGS-LONE-MATE-BESIDE-PAIR)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
import LungfishTestSupport

/// The streaming import keys a mate of a full pair on its whole pair, and a lone placed mate on itself alone. So a lone
/// mate that sits where a full pair's mate sits (same accession, start, strand and length) stayed a read of its own,
/// where samtools markdup, which sets the duplicate flags of the result's BAM, marks a single read in a pair's place as a
/// duplicate of the pair. Unique Reads then read above the BAM's flags. A lone mate now counts as unique only when no
/// full pair's mate and no other lone mate holds its place.
final class NaoMgsLoneMateBesidePairTests: XCTestCase {
    private static let sample = "walk_sample"
    private static let taxId = 82658

    private static let header = [
        "sample", "seq_id", "aligner_taxid_lca", "query_seq", "query_seq_rev", "query_qual", "query_qual_rev",
        "prim_align_genome_id_all", "prim_align_ref_start", "prim_align_ref_start_rev",
        "prim_align_edit_distance", "prim_align_edit_distance_rev", "query_len", "query_len_rev",
        "prim_align_query_rc", "prim_align_query_rc_rev", "prim_align_pair_status",
        "prim_align_best_alignment_score", "prim_align_best_alignment_score_rev", "prim_align_fragment_length",
        "prim_align_cigar", "prim_align_subject_title",
    ].joined(separator: "\t")

    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "naomgs-lone-mate")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// One row of 8-base mates on one accession, R1 forward and R2 reverse. A start of nil is written as NA, so a row
    /// with one nil start has one placed mate.
    private static func row(_ name: String, start: Int?, startRev: Int?) -> String {
        [
            sample, name, String(taxId), "ACGTACGT", "TGCATGCA", "IIIIIIII", "JJJJJJJJ", "X86557.1",
            start.map(String.init) ?? "NA", startRev.map(String.init) ?? "NA",
            "1", "2", "8", "8", "False", "True", "CP", "90", "88", "148", "8M", "Lordsdale virus",
        ].joined(separator: "\t")
    }

    private func importCounts(_ rows: [String]) async throws -> (hits: Int, unique: Int, duplicates: Int, accessionUnique: Int) {
        let input = root.appendingPathComponent("virus_hits_final.tsv")
        let dbURL = root.appendingPathComponent("hits.sqlite")
        try Data(([Self.header] + rows).joined(separator: "\n").utf8).write(to: input)
        _ = try await NaoMgsDatabase.createStreaming(at: dbURL, from: [input])
        let db = try NaoMgsDatabase(at: dbURL)
        let taxon = try XCTUnwrap(try db.fetchTaxonSummaryRows().first, "the sample has hits")
        let accession = try XCTUnwrap(
            try db.fetchAccessionSummaries(sample: Self.sample, taxId: Self.taxId).first, "the taxon has an accession"
        )
        return (taxon.hitCount, taxon.uniqueReadCount, taxon.pcrDuplicateCount, accession.uniqueReadCount)
    }

    /// Red at the base, with 3 unique reads. A full pair and a lone R1 in the place of the pair's R1: three placed
    /// mates, and the lone one is a duplicate of the pair's, as samtools markdup flags it.
    func testALoneMateInAPairsPlaceIsADuplicate() async throws {
        let counts = try await importCounts([
            Self.row("pair", start: 100, startRev: 400),
            Self.row("lone", start: 100, startRev: nil),
        ])

        XCTAssertEqual(counts.hits, 3, "two mates of the pair and the lone mate")
        XCTAssertEqual(counts.unique, 2, "the lone R1 sits where the pair's R1 sits")
        XCTAssertEqual(counts.duplicates, 1, "the lone mate is the one duplicate")
        XCTAssertEqual(counts.accessionUnique, 2, "the accession counts the same two reads")
    }

    /// Green at the base and after the change. A lone mate in a place no pair holds stays a read of its own, and two
    /// pairs that share one mate's place stay four reads.
    func testALoneMateInAPlaceOfItsOwnAndPairsSharingAMateStayUnique() async throws {
        let counts = try await importCounts([
            Self.row("pair_a", start: 100, startRev: 400),
            Self.row("pair_b", start: 100, startRev: 700),
            Self.row("lone", start: 900, startRev: nil),
        ])

        XCTAssertEqual(counts.hits, 5)
        XCTAssertEqual(counts.unique, 5, "no read repeats a place its own kind holds")
        XCTAssertEqual(counts.accessionUnique, 5)
    }
}
