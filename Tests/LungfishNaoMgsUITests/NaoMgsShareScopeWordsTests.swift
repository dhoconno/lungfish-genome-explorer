// NaoMgsShareScopeWordsTests.swift - The action bar says what a taxon's share is taken of (NAO-SHARE-SCOPE-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import AppKit
@testable import LungfishNaoMgsUI
@testable import LungfishIO
@testable import LungfishKit
import LungfishTestSupport

/// A taxon row is one taxon in one sample, and the action bar divides its hits by the hits of every selected sample.
/// With All Samples selected the walk read "28 hits (41.2%)", 28 of 68 hits in all samples, where a reader took it for
/// the share of the row's own sample (70.0%). The bar now names what the share is taken of.
@MainActor
final class NaoMgsShareScopeWordsTests: XCTestCase {

    /// Red at the base, which read "4 hits (50.0%)". Two samples with All Samples selected: the top row holds 4 of the
    /// 8 hits in both samples and all 4 of its own sample's, so the share is of the two samples and the bar says so.
    func testAllSamplesShareNamesTheSamplesItIsTakenOf() async throws {
        let directory = try TestTempDirectory.make(prefix: "NaoMgsShareScope")
        defer { TestTempDirectory.cleanup(directory) }

        // sample_a: two pairs of taxon 28875 (4 mates). sample_b: one pair each of 28875 and 10941 (4 mates).
        let input = directory.appendingPathComponent("virus_hits_final.tsv")
        try Self.pairedTSV(rows: [
            ("sample_a", 28875, "JN258371.1", 100), ("sample_a", 28875, "JN258371.1", 500),
            ("sample_b", 28875, "JN258371.1", 100), ("sample_b", 10941, "KP198630.1", 100),
        ]).write(to: input, atomically: true, encoding: .utf8)
        let databaseURL = directory.appendingPathComponent("hits.sqlite")
        _ = try await NaoMgsDatabase.createStreaming(at: databaseURL, from: [input])
        let database = try NaoMgsDatabase(at: databaseURL)
        let manifest = NaoMgsManifest(
            sampleName: "sample_a",
            sourceFilePath: input.path,
            hitCount: 4,
            taxonCount: 2,
            topTaxon: "Rotavirus A",
            topTaxonId: 28875
        )

        let controller = NaoMgsResultViewController()
        controller.metadataColumnController.userDefaults = makeTestDefaultsSuite(prefix: "NaoMgsShareScope").defaults
        controller.loadViewIfNeeded()
        controller.testDisableMiniBAMLoading = true
        controller.configure(database: database, manifest: manifest, bundleURL: directory)
        XCTAssertEqual(controller.selectedSamples, ["sample_a", "sample_b"], "a new view selects All Samples")

        controller.testTaxonomyTableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let info = controller.actionBar.infoLabel.stringValue
        XCTAssertTrue(
            info.hasSuffix("4 hits (50.0% of the hits in 2 samples)"),
            "The share is of both samples' hits and the bar names them, and the bar reads \"\(info)\""
        )
    }

    /// A NAO-MGS v2 TSV with one concordant read pair a row, 8-base mates, R2 140 bases after R1.
    private static func pairedTSV(rows: [(sample: String, taxId: Int, accession: String, start: Int)]) -> String {
        let columns = [
            "sample", "seq_id", "aligner_taxid_lca", "query_seq", "query_seq_rev", "query_qual", "query_qual_rev",
            "prim_align_genome_id_all", "prim_align_ref_start", "prim_align_ref_start_rev",
            "prim_align_edit_distance", "prim_align_edit_distance_rev", "query_len", "query_len_rev",
            "prim_align_query_rc", "prim_align_query_rc_rev", "prim_align_pair_status",
            "prim_align_best_alignment_score", "prim_align_best_alignment_score_rev",
            "prim_align_fragment_length", "prim_align_cigar", "prim_align_subject_title",
        ]
        var lines = [columns.joined(separator: "\t")]
        for (index, row) in rows.enumerated() {
            lines.append([
                row.sample, "read_\(index)", String(row.taxId), "ACGTACGT", "TGCATGCA", "IIIIIIII", "JJJJJJJJ",
                row.accession, String(row.start), String(row.start + 140), "0", "0", "8", "8", "False", "True", "CP",
                "90", "88", "148", "8M", "Virus \(row.taxId)",
            ].joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
