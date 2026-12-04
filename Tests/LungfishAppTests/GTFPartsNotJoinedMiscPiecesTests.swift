// GTFPartsNotJoinedMiscPiecesTests.swift - The words for a misc_feature, misc_RNA or ncRNA piece of an old GFF3 track
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GTF-WORDS-MISC-PARTS-NO-WORD (S3, backlog-zero X8-7). Before the importer fix a GFF3 feature written on several lines
// with one `ID` became one row a part. The words covered transcript, mRNA and CDS rows only, so a copy or an extraction
// of one piece of a misc_feature, a misc_RNA or an ncRNA (BIO measured HBB's misc_feature and HBBP1's misc_RNA) said
// nothing. A misc_RNA is stored under its own type string and reads as `.misc_feature` with that string kept, so the
// track has to be asked for rows of the stored type.

import AppKit
import XCTest
import SQLite3
@testable import LungfishCore
@testable import LungfishIO
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp

@MainActor
final class GTFPartsNotJoinedMiscPiecesTests: XCTestCase {
    private var scratch: URL!
    private let chromosome = "chr1"

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "gtf-misc-pieces-words")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    private func feature(_ ending: String) -> String {
        "This feature is stored as several parts in a GFF3 track that an older version made, so this sequence is only part of it. Import the GFF3 again to join the parts, remove the old track, then \(ending)."
    }

    private static let hbb = "ID=HBB-region;Name=HBB"
    private static let hbbp1 = "ID=rna-HBBP1;Name=HBBP1;transcript_id=NR_001589.1"
    private static let nc1 = "ID=nc1;Name=nc1"

    /// A bundle with one GFF3 track as an older version stored it: HBB's misc_feature and HBBP1's misc_RNA on three lines
    /// each, an ncRNA on two, a lone misc_feature, and a misc_feature and a misc_RNA that share the `ID` `mixed`.
    private func makeBundle() throws -> LungfishIO.ReferenceBundle {
        let bundleURL = scratch.appendingPathComponent("misc.lungfishref", isDirectory: true)
        let annotations = bundleURL.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotations, withIntermediateDirectories: true)
        let rows: [(String, Int, Int, String)] = [
            ("misc_feature", 100, 200, Self.hbb), ("misc_feature", 300, 400, Self.hbb), ("misc_feature", 500, 600, Self.hbb),
            ("misc_RNA", 700, 800, Self.hbbp1), ("misc_RNA", 900, 1000, Self.hbbp1), ("misc_RNA", 1100, 1200, Self.hbbp1),
            ("ncRNA", 1300, 1400, Self.nc1), ("ncRNA", 1500, 1600, Self.nc1),
            ("misc_feature", 1700, 1800, "ID=lone"),
            ("misc_feature", 1900, 2000, "ID=mixed"), ("misc_RNA", 2100, 2200, "ID=mixed"),
        ]
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(annotations.appendingPathComponent("genes.db").path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        defer { sqlite3_close(db) }
        var statements = [
            "CREATE TABLE annotations (name TEXT, type TEXT, chromosome TEXT, start INTEGER, \"end\" INTEGER, strand TEXT, attributes TEXT, block_count INTEGER, block_sizes TEXT, block_starts TEXT, gene_name TEXT)"
        ]
        for (type, start, end, attributes) in rows {
            statements.append(
                "INSERT INTO annotations (name, type, chromosome, start, \"end\", strand, attributes) VALUES ('n', '\(type)', '\(chromosome)', \(start), \(end), '+', '\(attributes)')"
            )
        }
        for sql in statements {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
        }
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "Misc words",
            identifier: "org.lungfish.tests.misc-words",
            source: SourceInfo(organism: "Test organism", assembly: "misc-words"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 3_000,
                chromosomes: [ChromosomeInfo(name: chromosome, length: 3_000, offset: 6, lineBases: 3_000, lineWidth: 3_001)]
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

    /// A row as the viewer builds it from the database.
    private func row(_ type: String, _ start: Int, _ end: Int, _ attributes: String) -> SequenceAnnotation {
        AnnotationDatabaseRecord(
            name: "n", type: type, chromosome: chromosome, start: start, end: end, strand: "+", attributes: attributes
        ).toAnnotation()
    }

    /// Each piece of HBB's misc_feature, HBBP1's misc_RNA (which carries a `transcript_id`, as an RNA row of a RefSeq GFF3
    /// does) and an ncRNA gets the feature words on every route. A feature has no protein, so a translation takes the
    /// extraction ending, as a transcript does.
    func testEachPieceOfAnOldMiscFeatureAMiscRNAAndAnNcRNAGetsTheFeatureWordsOnEveryRoute() throws {
        let bundle = try makeBundle()
        let expected: [(GTFPartsNotJoined.Route, String)] = [
            (.copy, feature("copy it again")),
            (.extraction, feature("extract it again")),
            (.translation, feature("extract it again")),
        ]
        let pieces: [(String, [(Int, Int)], String)] = [
            ("misc_feature", [(100, 200), (300, 400), (500, 600)], Self.hbb),
            ("misc_RNA", [(700, 800), (900, 1000), (1100, 1200)], Self.hbbp1),
            ("ncRNA", [(1300, 1400), (1500, 1600)], Self.nc1),
        ]
        for (type, spans, attributes) in pieces {
            for (start, end) in spans {
                for (route, words) in expected {
                    XCTAssertEqual(
                        GTFPartsNotJoined.words(for: row(type, start, end, attributes), in: bundle, route: route),
                        words, "\(type) piece \(start)-\(end) on \(route)"
                    )
                }
            }
        }
    }

    /// A pin. A lone misc row, a row whose `ID` only a row of another stored type shares (a misc_feature and a misc_RNA
    /// both read as `.misc_feature`) and a joined row of several parts get none.
    func testALoneMiscRowARowOnlyAnotherStoredTypeSharesAndAJoinedRowGetNoWords() throws {
        let bundle = try makeBundle()
        let joined = SequenceAnnotation(
            type: .misc_feature, name: "HBB", chromosome: chromosome,
            intervals: [AnnotationInterval(start: 100, end: 200), AnnotationInterval(start: 300, end: 400)],
            strand: .forward, qualifiers: ["ID": AnnotationQualifier("HBB-region")]
        )
        for route in [GTFPartsNotJoined.Route.translation, .copy, .extraction] {
            XCTAssertNil(GTFPartsNotJoined.words(for: row("misc_feature", 1700, 1800, "ID=lone"), in: bundle, route: route), "lone")
            XCTAssertNil(GTFPartsNotJoined.words(for: row("misc_feature", 1900, 2000, "ID=mixed"), in: bundle, route: route))
            XCTAssertNil(GTFPartsNotJoined.words(for: row("misc_RNA", 2100, 2200, "ID=mixed"), in: bundle, route: route))
            XCTAssertNil(GTFPartsNotJoined.words(for: joined, in: bundle, route: route), "a joined row on \(route)")
        }
    }

    /// A selection that holds misc pieces asks the track once for each kind of sentence, and the misc types are one kind.
    func testASelectionOfPiecesAsksTheTrackOncePerKindOfSentenceAndTheMiscTypesAreOneKind() {
        let types: [AnnotationType] = [.misc_feature, .ncRNA, .cds, .misc_feature, .transcript, .mRNA, .cds]
        var asked: [Int] = []
        let shown = GTFPartsNotJoined.sentences(forTypes: types) { index in
            asked.append(index)
            switch types[index] {
            case .cds: return GTFPartsNotJoined.cdsWords(for: .extraction)
            case .transcript, .mRNA: return GTFPartsNotJoined.transcriptWords(for: .extraction)
            default: return self.feature("extract it again")
            }
        }
        XCTAssertEqual(
            shown, [feature("extract it again"), GTFPartsNotJoined.cdsWords(for: .extraction), GTFPartsNotJoined.transcriptWords(for: .extraction)]
        )
        XCTAssertEqual(asked, [0, 2, 4], "the track is asked once for each kind of sentence")
    }

    /// The sheet names the feature's parts, not the exons of a transcript, and still says first that the copy or the
    /// extraction worked.
    func testTheSheetNamesTheFeaturesPartsAndNotTheExonsOfATranscript() {
        let copied = GTFPartsNotJoined.report(words: feature("copy it again"), type: .misc_feature)
        XCTAssertEqual(copied.title, "Copied. The parts of this feature are not joined")
        XCTAssertEqual(copied.failedStep, "Join the parts of this feature")
        XCTAssertEqual(
            copied.whatHappened,
            "This feature is stored as several parts in a GFF3 track that an older version made, so this sequence is only part of it."
        )
        XCTAssertEqual(
            copied.nextStep, "Import the GFF3 again to join the parts, remove the old track, then copy it again."
        )
        XCTAssertEqual(
            GTFPartsNotJoined.report(words: feature("extract it again"), type: .misc_feature).title,
            "Extracted. The parts of this feature are not joined"
        )
    }
}
