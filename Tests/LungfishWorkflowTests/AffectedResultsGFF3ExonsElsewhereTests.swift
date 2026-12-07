// AffectedResultsGFF3ExonsElsewhereTests.swift - The affected row of a GFF3 or GTF transcript joined to exons elsewhere
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
@testable import LungfishWorkflow

/// Lane AFF7 row A (review GXI SF1, ruling BIO-D Q2), GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID. Up to 15288 the annotation database
/// joined a transcript's exons on another sequence or the other strand into its blocks, and the fix (lane GXI's ef7fe8357)
/// changes only new imports. The row shows on the record of an annotation import that read a GFF3 or GTF file, which is the
/// root of `import fasta --annotations` from 51b7d6a96 to 15288 too, and on an `import fasta` record from before 51b7d6a96,
/// whose recorded inputs are the FASTA only, when its command names a GFF3 or GTF file.
final class AffectedResultsGFF3ExonsElsewhereTests: XCTestCase {
    private let rowID = "GFF3-EXON-CHILDREN-BY-ID-ANY-SEQID"

    private func record(
        _ workflow: String, app: String = "Lungfish 2026.11.23 (15288)", argv: [String] = [], inputs: [String] = []
    ) -> ProvenanceEnvelope {
        var envelope = ProvenanceEnvelope.fixture()
        envelope.workflowName = workflow
        envelope.runtimeIdentity = ProvenanceRuntimeIdentity(appVersion: app)
        envelope.argv = argv
        envelope.files = inputs.map {
            ProvenanceFileDescriptor(
                path: $0, checksumSHA256: String(repeating: "a", count: 64), fileSize: 12, format: .unknown, role: .input
            )
        }
        return envelope
    }

    private func shown(_ envelope: ProvenanceEnvelope) -> [String] {
        guard let kind = AffectedResults.kind(of: envelope) else { return [] }
        return AffectedResults.rows(for: envelope, kind: kind).map(\.backlogID)
    }

    func testTheRowNamesItsKindBuildsFixAndWords() throws {
        let row = try XCTUnwrap(AffectedResults.rows.first { $0.backlogID == rowID }, rowID)
        XCTAssertEqual(row.kinds, [.annotationTrackImport], "an extraction record names no track or source format")
        XCTAssertNil(row.firstBuild, "the GFF3 grouping is older than 9021bab94 (2654) and was not traced past it")
        XCTAssertEqual(row.lastBuild, 15288, "Preview 2026.11.23 lacks ef7fe8357")
        XCTAssertEqual(row.fixCommit, "ef7fe8357", "lane GXI's fix")
        XCTAssertEqual(AffectedResults.fixCommitBuilds["ef7fe8357"], 17236)
        XCTAssertEqual(row.sentence, "If this track or result came from a GFF3 or GTF file in which a transcript had exons on "
            + "another sequence or on the other strand, as in trans-splicing, the old version joined those exons into the "
            + "transcript, so Extract Sequence gave it wrong bases.")
        XCTAssertEqual(row.whatToDo, "Import the GFF3 or GTF file again with this version, which builds each transcript from "
            + "the exons on its own sequence and strand, then remove the old track and extract again.")
    }

    func testExonsElsewhereRowShowsOnAnOldAnnotationTrack() {
        let root = "lungfish annotation track import"
        XCTAssertTrue(shown(record(root, inputs: ["/p/genes.gff3"])).contains(rowID), "a GFF3 track of 15288")
        XCTAssertTrue(shown(record(root, inputs: ["/p/genes.gtf.gz"])).contains(rowID), "a GTF track of 15288")
        XCTAssertTrue(shown(record("NativeBundleBuilder.build", inputs: ["/p/genes.gff"])).contains(rowID), "bundle create")
        XCTAssertFalse(shown(record(root, app: "Lungfish 2026.12.1 (99999)", inputs: ["/p/genes.gff3"])).contains(rowID),
                       "a build after lastBuild and after the fix")
        XCTAssertFalse(shown(record(root, inputs: ["/p/peaks.bed"])).contains(rowID), "a BED track has no transcript")
    }

    func testAnImportFastaRecordThatNamesAGFF3InItsCommandShowsTheRow() {
        let root = "lungfish import fasta"
        let app = "Lungfish 2026.10.10 (7002)"
        let withGFF3 = record(root, app: app, argv: ["lungfish-cli", "import", "fasta", "/p/ref.fa", "--annotations",
                                                       "/p/genes.gff3"], inputs: ["/p/ref.fa"])
        XCTAssertEqual(AffectedResults.kind(of: withGFF3), .annotationTrackImport)
        XCTAssertTrue(shown(withGFF3).contains(rowID), "import fasta with a GFF3 before 51b7d6a96")
        XCTAssertTrue(shown(withGFF3).contains("ANNOT-IMPORT-SAME-SITE-DEDUP"), "the same shared GFF3 build, 54 to 14223")
        XCTAssertTrue(shown(withGFF3).contains("MULTIPART-PLACEHOLDER-ID-MERGES-SEPARATE-FEATURES"), "a bundle built with GFF3")
        let oneWord = record(root, app: app, argv: ["lungfish-cli", "import", "fasta", "/p/ref.fa", "--annotations=/p/a.gtf"])
        XCTAssertTrue(shown(oneWord).contains(rowID), "the one-word form")
        let fastaOnly = record(root, app: app, argv: ["lungfish-cli", "import", "fasta", "/p/ref.fa"], inputs: ["/p/ref.fa"])
        XCTAssertNil(AffectedResults.kind(of: fastaOnly), "a FASTA import with no annotations is no kind")
        let bedOnly = record(root, app: app, argv: ["lungfish-cli", "import", "fasta", "/p/ref.fa", "--annotations", "/p/a.bed"])
        // Before 51b7d6a96 (build 9161) an import fasta built the bundle with NativeBundleBuilder, which cut a BED end at the
        // record's last base, so such a record names the BED bundle kind of lane C-CLIP-AFF and no row of a GFF3 file.
        XCTAssertNotEqual(AffectedResults.kind(of: bedOnly), .annotationTrackImport, "a BED file holds no transcript")
        XCTAssertFalse(shown(bedOnly).contains(rowID), "a BED file holds no transcript")
    }
}
