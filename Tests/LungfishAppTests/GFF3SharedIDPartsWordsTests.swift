// GFF3SharedIDPartsWordsTests.swift - The words for a GFF3 row that an older version stored one row a part
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GFF3-SHARED-ID-TRACK-WORDS-BEFORE-USE (SCR2 rulings/UX-b.md:50, BIO-EXPORT-REOPEN-MULTIPART-17R section 5). Before
// the importer fix a GFF3 feature written on several lines with one `ID` became one row a part, each with the shared
// `ID` and no blocks, so a copy or an extraction of a row gives one part with no word. The GTF words now also cover such
// a row, with the remedy to import the GFF3 again. A row that was joined (several parts) or whose `ID` no other row of
// its type shares gets none.

import AppKit
import XCTest
import SQLite3
@testable import LungfishCore
@testable import LungfishIO
import LungfishKit
import LungfishTestSupport
@testable import LungfishApp

@MainActor
final class GFF3SharedIDPartsWordsTests: XCTestCase {
    private var scratch: URL!
    private let chromosome = "chr1"

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "gff3-shared-id-words")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    private func cds(_ end: String) -> String {
        "This CDS is stored as several parts in a GFF3 track that an older version made, so this \(end)"
    }

    private func transcript(_ end: String) -> String {
        "This transcript is stored as several parts in a GFF3 track that an older version made, so this \(end)"
    }

    private let join = "Import the GFF3 again to join the parts, remove the old track, then"

    /// A bundle with one GFF3 track as an older version stored it: CDS `cds1` and mRNA `rna1` each in three piece rows that
    /// share their `ID`, a lone CDS `cds3`, an mRNA and a CDS that share the `ID` `mixed`, and `far`, whose other piece is
    /// on another chromosome.
    private func makeBundle() throws -> LungfishIO.ReferenceBundle {
        let bundleURL = scratch.appendingPathComponent("gff3.lungfishref", isDirectory: true)
        let annotations = bundleURL.appendingPathComponent("annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: annotations, withIntermediateDirectories: true)
        let rows: [(String, String, Int, Int, String)] = [
            ("CDS", chromosome, 100, 200, "ID=cds1;Name=geneA"),
            ("CDS", chromosome, 300, 400, "ID=cds1;Name=geneA"),
            ("CDS", chromosome, 500, 600, "ID=cds1;Name=geneA"),
            ("mRNA", chromosome, 50, 200, "ID=rna1;Name=geneA"),
            ("mRNA", chromosome, 300, 400, "ID=rna1;Name=geneA"),
            ("mRNA", chromosome, 500, 700, "ID=rna1;Name=geneA"),
            ("CDS", chromosome, 900, 1000, "ID=cds3;Name=geneB"),
            ("mRNA", chromosome, 1100, 1200, "ID=mixed"),
            ("CDS", chromosome, 1300, 1400, "ID=mixed"),
            ("CDS", chromosome, 1500, 1600, "ID=far"),
            ("CDS", "chr2", 100, 200, "ID=far"),
        ]
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(annotations.appendingPathComponent("genes.db").path, &handle), SQLITE_OK)
        let db = try XCTUnwrap(handle)
        defer { sqlite3_close(db) }
        var statements = [
            "CREATE TABLE annotations (name TEXT, type TEXT, chromosome TEXT, start INTEGER, \"end\" INTEGER, strand TEXT, attributes TEXT, block_count INTEGER, block_sizes TEXT, block_starts TEXT, gene_name TEXT)"
        ]
        for (type, chrom, start, end, attributes) in rows {
            statements.append(
                "INSERT INTO annotations (name, type, chromosome, start, \"end\", strand, attributes) VALUES ('n', '\(type)', '\(chrom)', \(start), \(end), '+', '\(attributes)')"
            )
        }
        for sql in statements {
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, sql)
        }
        let manifest = BundleManifest(
            formatVersion: "1.0",
            name: "GFF3 words",
            identifier: "org.lungfish.tests.gff3-words",
            source: SourceInfo(organism: "Test organism", assembly: "gff3-words"),
            genome: GenomeInfo(
                path: "genome/sequence.fa", indexPath: "genome/sequence.fa.fai", totalLength: 2_000,
                chromosomes: [ChromosomeInfo(name: chromosome, length: 2_000, offset: 6, lineBases: 2_000, lineWidth: 2_001)]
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

    /// Three piece rows that share `ID=cds1` give the CDS words on each route, from any of the three rows.
    func testThreePieceCDSRowsThatShareAnIDGetTheWordsOnEveryRoute() throws {
        let bundle = try makeBundle()
        let expected: [(GTFPartsNotJoined.Route, String)] = [
            (.translation, cds("protein is only part of it. \(join) copy the translation again.")),
            (.copy, cds("sequence is only part of it. \(join) copy it again.")),
            (.extraction, cds("sequence is only part of it. \(join) extract it again.")),
        ]
        for (start, end) in [(100, 200), (300, 400), (500, 600)] {
            for (route, words) in expected {
                XCTAssertEqual(
                    GTFPartsNotJoined.words(for: row("CDS", start, end, "ID=cds1;Name=geneA"), in: bundle, route: route),
                    words, "CDS piece \(start)-\(end) on \(route)"
                )
            }
        }
    }

    /// An mRNA piece row gets the transcript words, which say what the person did.
    func testAnMRNAPieceRowGetsTheTranscriptWords() throws {
        let bundle = try makeBundle()
        let piece = row("mRNA", 300, 400, "ID=rna1;Name=geneA")
        XCTAssertEqual(
            GTFPartsNotJoined.words(for: piece, in: bundle, route: .copy),
            transcript("sequence is only part of it. \(join) copy it again.")
        )
        XCTAssertEqual(
            GTFPartsNotJoined.words(for: piece, in: bundle, route: .extraction),
            transcript("sequence is only part of it. \(join) extract it again.")
        )
    }

    /// A joined row of several parts gets none, nor does a lone row, a row whose `ID` only a row of another type shares,
    /// or a row whose other piece is on another chromosome.
    func testAJoinedRowAndARowNoOtherRowOfItsTypeSharesGetNoWords() throws {
        let bundle = try makeBundle()
        let joined = SequenceAnnotation(
            type: .cds, name: "geneA", chromosome: chromosome,
            intervals: [AnnotationInterval(start: 100, end: 200), AnnotationInterval(start: 300, end: 400),
                        AnnotationInterval(start: 500, end: 600)],
            strand: .forward, qualifiers: ["ID": AnnotationQualifier("cds1")]
        )
        for route in [GTFPartsNotJoined.Route.translation, .copy, .extraction] {
            XCTAssertNil(GTFPartsNotJoined.words(for: joined, in: bundle, route: route), "a joined row on \(route)")
            XCTAssertNil(GTFPartsNotJoined.words(for: row("CDS", 900, 1000, "ID=cds3"), in: bundle, route: route), "lone")
            XCTAssertNil(GTFPartsNotJoined.words(for: row("mRNA", 1100, 1200, "ID=mixed"), in: bundle, route: route))
            XCTAssertNil(GTFPartsNotJoined.words(for: row("CDS", 1300, 1400, "ID=mixed"), in: bundle, route: route))
            XCTAssertNil(GTFPartsNotJoined.words(for: row("CDS", 1500, 1600, "ID=far"), in: bundle, route: route))
        }
    }

    /// The sheet's two parts are the sentence that says what is so and the one that says what to do.
    func testTheReportSplitsTheGFF3WordsIntoWhatHappenedAndTheNextStep() throws {
        let words = try XCTUnwrap(
            GTFPartsNotJoined.words(for: row("CDS", 100, 200, "ID=cds1"), in: try makeBundle(), route: .extraction)
        )
        let report = GTFPartsNotJoined.report(words: words)
        XCTAssertEqual(report.whatHappened, cds("sequence is only part of it."))
        XCTAssertEqual(report.nextStep, "\(join) extract it again.")
    }
}
