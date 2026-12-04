// AnnotationTableDrawerSplitPieceWordsTests.swift - The drawer's annotation of a split piece gets the parts words
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-DRAWER-COPY-NO-ATTRIBUTES (probe lane PA2, review X8-7 backlog 2). The review read the drawer's flat
// fallback annotation (`AnnotationTableDrawerView.makeAnnotation(from:)` and the viewer's drawer selection), which holds
// no attributes, and asked whether Copy or Extract from the drawer then gets no words for one piece of a feature an older
// version stored in parts. The probe builds the drawer's annotation for each piece the way Copy as FASTA, Copy
// Translation and Extract do, and the viewer's selected annotation the way a drawer click sets it, and asks
// `GTFPartsNotJoined.words(for:in:route:)` for each.

import AppKit
import XCTest
@testable import LungfishCore
@testable import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishTestSupport
@testable import LungfishApp

@MainActor
final class AnnotationTableDrawerSplitPieceWordsTests: XCTestCase {
    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "drawer-split-piece-words")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    /// The pieces an older version stored one row a part: a misc_RNA of a RefSeq GFF3 (with a `transcript_id`), a GFF3
    /// CDS that shares its `ID`, and a GTF CDS that shares its `transcript_id`.
    private static let pieces: [(type: String, name: String, spans: [(Int, Int)], attributes: String)] = [
        ("misc_RNA", "HBBP1", [(700, 800), (900, 1000), (1100, 1200)], "ID=rna-HBBP1;Name=HBBP1;transcript_id=NR_001589.1"),
        ("CDS", "cds-X", [(1300, 1400), (1500, 1600)], "ID=cds-X;Name=X"),
        ("CDS", "t1-cds", [(2000, 2100), (2200, 2300)], "gene_id=g1;transcript_id=t1"),
    ]

    /// Each piece's annotation from the drawer (Copy as FASTA, Copy Translation, Extract) and from a drawer click (the
    /// viewer's selected annotation) gets the words a viewer click gets: the feature words for the misc_RNA, the GFF3
    /// words for the shared-`ID` CDS and the GTF words for the shared-`transcript_id` CDS.
    func testTheDrawersAnnotationOfEachSplitPieceGetsThePartsWords() throws {
        let (bundle, index) = try makeBundleAndIndex()
        let drawer = AnnotationTableDrawerView(frame: NSRect(x: 0, y: 0, width: 455, height: 300))
        drawer.searchIndex = index
        let expected: [String: String] = [
            "HBBP1": "This feature is stored as several parts in a GFF3 track that an older version made, so this sequence is only part of it. Import the GFF3 again to join the parts, remove the old track, then copy it again.",
            "cds-X": GTFPartsNotJoined.gff3Words(isCDS: true, for: .copy),
            "t1-cds": GTFPartsNotJoined.cdsWords(for: .copy),
        ]
        let rows = index.allResults
        XCTAssertEqual(rows.count, 7, "every piece is a row of the drawer")
        for row in rows {
            let fromDrawer = drawer.makeAnnotation(from: row)
            XCTAssertNotNil(fromDrawer.qualifiers["ID"] ?? fromDrawer.qualifiers["transcript_id"], "\(row.name) keeps its attributes")
            XCTAssertEqual(
                GTFPartsNotJoined.words(for: fromDrawer, in: bundle, route: .copy), expected[row.name],
                "the drawer's annotation of \(row.name) \(row.start)-\(row.end)"
            )
            let selected = try XCTUnwrap(index.lookupSequenceAnnotation(for: row), "\(row.name) is found again")
            XCTAssertEqual(
                GTFPartsNotJoined.words(for: selected, in: bundle, route: .copy), expected[row.name],
                "the selected annotation of \(row.name) \(row.start)-\(row.end)"
            )
        }
    }

    // MARK: - Fixture

    /// A one-sequence bundle with one BED track that holds every piece, and the search index the drawer reads.
    private func makeBundleAndIndex() throws -> (LungfishIO.ReferenceBundle, AnnotationSearchIndex) {
        let bundleURL = scratch.appendingPathComponent("pieces.lungfishref", isDirectory: true)
        for member in ["genome", "annotations"] {
            try FileManager.default.createDirectory(
                at: bundleURL.appendingPathComponent(member, isDirectory: true), withIntermediateDirectories: true
            )
        }
        let bases = String(repeating: "ACGTTGCAAC", count: 300)
        try (">chr1\n" + bases + "\n").write(to: bundleURL.appendingPathComponent("genome/sequence.fa"), atomically: true, encoding: .utf8)
        try "chr1\t3000\t6\t3000\t3001\n"
            .write(to: bundleURL.appendingPathComponent("genome/sequence.fa.fai"), atomically: true, encoding: .utf8)
        var lines: [String] = []
        for piece in Self.pieces {
            for (start, end) in piece.spans {
                lines.append(
                    "chr1\t\(start)\t\(end)\t\(piece.name)\t0\t+\t\(start)\t\(end)\t0\t1\t\(end - start),\t0,\t\(piece.type)\t\(piece.attributes)"
                )
            }
        }
        let bed = scratch.appendingPathComponent("pieces.bed")
        try (lines.joined(separator: "\n") + "\n").write(to: bed, atomically: true, encoding: .utf8)
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: bundleURL.appendingPathComponent("annotations/genes.db"))
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Pieces",
            identifier: "org.lungfish.tests.drawer-split-pieces",
            source: SourceInfo(organism: "Test organism", assembly: "pieces"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 3000,
                chromosomes: [ChromosomeInfo(name: "chr1", length: 3000, offset: 6, lineBases: 3000, lineWidth: 3001)]
            ),
            annotations: [
                AnnotationTrackInfo(id: "genes", name: "genes", path: "annotations/genes.bb", databasePath: "annotations/genes.db")
            ]
        )
        try manifest.save(to: bundleURL)
        let bundle = LungfishIO.ReferenceBundle(url: bundleURL, manifest: manifest)
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: bundle, chromosomes: [])
        return (bundle, index)
    }
}
