// GTFPartsNotJoinedWordsCountTests.swift - The batch count of the parts words gives what asking each record gives
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// EXTRACT-ANNOTATIONS-PARTS-NOTE-THIN, review W3A-10 B1. `bundle extract-annotations` says how many of the extracted
// records each parts sentence holds for. Asking `words(for:in:route:)` for each record opens the track database and reads
// every row of the record's chromosome each time, so the count reads each part type of each track once instead. This pins
// that the batch count equals the count of records whose own words are that sentence.

import Foundation
import SQLite3
import XCTest
import LungfishCore
@testable import LungfishIO

final class GTFPartsNotJoinedWordsCountTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("gtf-parts-words-count-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private typealias Row = (
        chromosome: String, type: String, start: Int, end: Int, attributes: String, blockSizes: String?, blockStarts: String?
    )

    /// One track holding each kind of row the count meets.
    private static let rows: [Row] = [
        // Two GTF transcripts whose CDS lines an older import stored one row a part.
        ("chr1", "CDS", 100, 200, "ID=c1a;transcript_id=tx1", nil, nil),
        ("chr1", "CDS", 250, 300, "ID=c1b;transcript_id=tx1", nil, nil),
        ("chr1", "CDS", 350, 400, "ID=c1c;transcript_id=tx1", nil, nil),
        ("chr1", "CDS", 500, 560, "ID=c2a;transcript_id=tx2", nil, nil),
        ("chr1", "CDS", 600, 650, "ID=c2b;transcript_id=tx2", nil, nil),
        // A CDS of one part with no other row of its transcript on its chromosome, which is whole.
        ("chr1", "CDS", 700, 760, "ID=c3;transcript_id=tx3", nil, nil),
        ("chr2", "CDS", 700, 760, "ID=c3other;transcript_id=tx3", nil, nil),
        // A CDS joined in one row of two intervals, as a current import writes it.
        ("chr1", "CDS", 800, 1000, "ID=c4;transcript_id=tx4", "100,100", "0,100"),
        // GFF3 misc_feature parts that share an `ID`.
        ("chr1", "misc_feature", 1100, 1150, "ID=m1", nil, nil),
        ("chr1", "misc_feature", 1200, 1250, "ID=m1", nil, nil),
        // Two parts of one CDS whose stored types differ only in case.
        ("chr1", "cds", 1300, 1350, "ID=c5a;transcript_id=tx5", nil, nil),
        ("chr1", "CDS", 1400, 1450, "ID=c5b;transcript_id=tx5", nil, nil),
        // A transcript of one part with its exon rows, and a one-exon transcript whose one exon has the transcript's span.
        ("chr1", "transcript", 100, 400, "ID=t1;transcript_id=tx1", nil, nil),
        ("chr1", "exon", 100, 200, "transcript_id=tx1", nil, nil),
        ("chr1", "exon", 250, 400, "transcript_id=tx1", nil, nil),
        ("chr1", "transcript", 1500, 1600, "ID=t6;transcript_id=tx6", nil, nil),
        ("chr1", "exon", 1500, 1600, "transcript_id=tx6", nil, nil),
    ]

    /// For each sentence the records earn, `wordsCounts` gives the number of records whose `words(for:in:route:)` is that
    /// sentence, and it counts no other sentence.
    func testTheBatchCountEqualsThePerRecordWords() throws {
        let bundle = try makeBundle(rows: Self.rows)
        let annotations = Self.rows.map { row in
            AnnotationDatabaseRecord(
                name: "n", type: row.type, chromosome: row.chromosome, start: row.start, end: row.end, strand: "+",
                attributes: row.attributes, blockCount: row.blockSizes == nil ? nil : 2,
                blockSizes: row.blockSizes, blockStarts: row.blockStarts
            ).toAnnotation(trackID: "genes")
        }
        let perRecord = annotations.map { GTFPartsNotJoined.words(for: $0, in: bundle, route: .extraction) }
        let sentences = Set(perRecord.compactMap { $0 })
        XCTAssertEqual(sentences, [
            GTFPartsNotJoined.cdsWords(for: .extraction),
            GTFPartsNotJoined.miscWords(for: .extraction),
            GTFPartsNotJoined.transcriptWords(for: .extraction),
        ], "the track earns each kind of sentence, so each count is tested")

        let counts = GTFPartsNotJoined.wordsCounts(for: annotations, in: bundle, route: .extraction)

        for sentence in sentences {
            XCTAssertEqual(counts[sentence], perRecord.filter { $0 == sentence }.count, sentence)
        }
        XCTAssertEqual(Set(counts.keys), sentences, "no sentence is counted that no record earns")
    }

    /// `parts.lungfishref` with one track `genes` whose database holds `rows`.
    private func makeBundle(rows: [Row]) throws -> LungfishIO.ReferenceBundle {
        let bundleURL = root.appendingPathComponent("parts.lungfishref", isDirectory: true)
        let annotations = bundleURL.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotations, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(annotations.appendingPathComponent("genes.db").path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        defer { sqlite3_close(db) }
        var statements = [
            "CREATE TABLE annotations (name TEXT, type TEXT, chromosome TEXT, start INTEGER, \"end\" INTEGER, strand TEXT, attributes TEXT, block_count INTEGER, block_sizes TEXT, block_starts TEXT, gene_name TEXT)"
        ]
        for row in rows {
            let blocks = row.blockSizes.map { "2, '\($0)', '\(row.blockStarts ?? "")'" } ?? "NULL, NULL, NULL"
            statements.append(
                "INSERT INTO annotations (name, type, chromosome, start, \"end\", strand, attributes, block_count, block_sizes, block_starts) VALUES ('n', '\(row.type)', '\(row.chromosome)', \(row.start), \(row.end), '+', '\(row.attributes)', \(blocks))"
            )
        }
        for sql in statements {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
        }
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Parts count",
            identifier: "org.lungfish.tests.parts-words-count",
            source: SourceInfo(organism: "Test organism", assembly: "parts-count"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 4_000,
                chromosomes: [
                    ChromosomeInfo(name: "chr1", length: 2_000, offset: 6, lineBases: 2_000, lineWidth: 2_001),
                    ChromosomeInfo(name: "chr2", length: 2_000, offset: 2_013, lineBases: 2_000, lineWidth: 2_001),
                ]
            ),
            annotations: [
                AnnotationTrackInfo(
                    id: "genes", name: "genes", path: "annotations/genes.bb", databasePath: "annotations/genes.db",
                    featureCount: rows.count
                )
            ]
        )
        return LungfishIO.ReferenceBundle(url: bundleURL, manifest: manifest)
    }
}
