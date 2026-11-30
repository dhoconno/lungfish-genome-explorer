// AnnotationDatabaseMergedPartAttributesTests.swift - The attributes of a row merged from several lines
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GTF-MERGED-CDS-KEEPS-FIRST-LINE-ATTRIBUTES and MULTIPART-MERGE-DROPS-LATER-ATTRIBUTES (S3, one rule, BIO-c:57).
// A merged row kept the first line's attributes, so a GTF CDS on three exons said exon_number 1 and the first exon's
// exon_id, and a later line's Dbxref or Note was dropped with no word. A merged row keeps an attribute whose value is
// the same on every line. Where lines differ, a GFF3 list attribute (Dbxref, Note, Alias, Ontology_term) keeps its
// distinct values joined in line order, and any other attribute that differs is left out.

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class AnnotationDatabaseMergedPartAttributesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "merged-part-attributes")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// Imports `lines` and returns every row stored on chrT of `type`.
    private func rows(of type: String, importing lines: [String], file: String) async throws -> [AnnotationDatabaseRecord] {
        let sourceURL = root.appendingPathComponent(file)
        try (lines.joined(separator: "\n") + "\n").write(to: sourceURL, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("\(file).db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: sourceURL, outputURL: databaseURL)
        return try AnnotationDatabase(url: databaseURL)
            .queryByRegion(chromosome: "chrT", start: 0, end: 100_000, limit: 1000)
            .filter { $0.type == type }
    }

    private func attributes(of row: AnnotationDatabaseRecord) -> [String: String] {
        AnnotationDatabase.parseAttributes(row.attributes ?? "")
    }

    // MARK: - GTF

    /// A GTF CDS on three exons is one row. exon_number and exon_id name one exon each, so the whole CDS holds
    /// neither, and the attributes every line shares stay.
    func testAGTFCDSOnThreeExonsMergesToARowWithNoExonNumberOrExonID() async throws {
        let shared = #"gene_id "g1"; transcript_id "t1"; gene_name "G1";"#
        let cds = try await rows(of: "CDS", importing: [
            "chrT\ttest\ttranscript\t101\t600\t.\t+\t.\t\(shared)",
            "chrT\ttest\texon\t101\t200\t.\t+\t.\t\(shared) exon_number 1; exon_id \"e1\";",
            "chrT\ttest\texon\t301\t400\t.\t+\t.\t\(shared) exon_number 2; exon_id \"e2\";",
            "chrT\ttest\texon\t501\t600\t.\t+\t.\t\(shared) exon_number 3; exon_id \"e3\";",
            "chrT\ttest\tCDS\t151\t200\t.\t+\t0\t\(shared) exon_number 1; exon_id \"e1\";",
            "chrT\ttest\tCDS\t301\t400\t.\t+\t1\t\(shared) exon_number 2; exon_id \"e2\";",
            "chrT\ttest\tCDS\t501\t550\t.\t+\t0\t\(shared) exon_number 3; exon_id \"e3\";",
        ], file: "three-exons.gtf")

        XCTAssertEqual(cds.count, 1, "the three CDS lines of t1 are one row")
        let row = try XCTUnwrap(cds.first)
        XCTAssertEqual(row.blockCount, 3)
        let merged = attributes(of: row)
        XCTAssertNil(merged["exon_number"], "exon_number names one exon, not the CDS. \(merged)")
        XCTAssertNil(merged["exon_id"], "exon_id names one exon, not the CDS. \(merged)")
        XCTAssertEqual(merged["gene_id"], "g1", "an attribute every line shares stays")
        XCTAssertEqual(merged["transcript_id"], "t1", "an attribute every line shares stays")
        XCTAssertEqual(merged["gene_name"], "G1", "an attribute every line shares stays")
        XCTAssertEqual(row.fivePrimePhase, 0, "the row's phase is still its 5' line's")
    }

    // MARK: - GFF3 list attributes

    /// GFF3 CDS parts with Dbxref A and B give `Dbxref=A,B`, and a Note both lines hold stays one Note.
    func testGFF3CDSPartsWithDbxrefAAndBGiveBothAndASharedNoteStaysOne() async throws {
        let cds = try await rows(of: "CDS", importing: [
            "chrT\ttest\tCDS\t101\t200\t.\t+\t0\tID=cds1;Parent=mRNA1;Dbxref=A;Note=shared note",
            "chrT\ttest\tCDS\t301\t400\t.\t+\t2\tID=cds1;Parent=mRNA1;Dbxref=B;Note=shared note",
        ], file: "dbxref.gff3")

        XCTAssertEqual(cds.count, 1, "two lines with one ID are one row")
        let row = try XCTUnwrap(cds.first)
        let merged = attributes(of: row)
        XCTAssertEqual(merged["Dbxref"], "A,B", "both lines' Dbxref values, in line order. \(merged)")
        XCTAssertEqual(merged["Note"], "shared note", "a Note both lines hold is one Note. \(merged)")
        let notes = (row.attributes ?? "").split(separator: ";").filter { $0.hasPrefix("Note=") }
        XCTAssertEqual(notes.count, 1, "one Note pair. \(row.attributes ?? "")")
        XCTAssertEqual(merged["ID"], "cds1")
        XCTAssertEqual(merged["Parent"], "mRNA1")
    }

    /// Each of the four list attributes keeps its distinct values in line order, and a value two lines share is
    /// written once.
    func testEachListAttributeKeepsItsDistinctValuesInLineOrder() async throws {
        let parts = try await rows(of: "misc_feature", importing: [
            "chrT\ttest\tmisc_feature\t101\t200\t.\t-\t.\tID=m1;Dbxref=B,C;Note=second;Alias=a2;Ontology_term=GO:2",
            "chrT\ttest\tmisc_feature\t301\t400\t.\t-\t.\tID=m1;Dbxref=A,B;Note=first;Alias=a1;Ontology_term=GO:1",
            "chrT\ttest\tmisc_feature\t501\t600\t.\t-\t.\tID=m1;Dbxref=C;Note=first;Alias=a2;Ontology_term=GO:2",
        ], file: "lists.gff3")

        XCTAssertEqual(parts.count, 1, "three lines with one ID are one row")
        let merged = attributes(of: try XCTUnwrap(parts.first))
        XCTAssertEqual(merged["Dbxref"], "B,C,A", "\(merged)")
        XCTAssertEqual(merged["Note"], "second,first", "\(merged)")
        XCTAssertEqual(merged["Alias"], "a2,a1", "\(merged)")
        XCTAssertEqual(merged["Ontology_term"], "GO:2,GO:1", "\(merged)")
    }

    /// A shared exon written once for each transcript keeps both parents, the GFF3 form for a shared exon. Parent and
    /// Derives_from are lists, as `GFF3Writer.listAttributeKeys` names them (review W8-5 SF1).
    func testADifferingParentJoinsBothParents() async throws {
        let rows = try await rows(of: "exon", importing: [
            "chrT\ttest\texon\t101\t200\t.\t+\t.\tID=e1;Parent=tx1;Derives_from=d1",
            "chrT\ttest\texon\t101\t200\t.\t+\t.\tID=e1;Parent=tx2;Derives_from=d2",
        ], file: "parent.gff3")

        XCTAssertEqual(rows.count, 1, "two lines with one ID are one row")
        XCTAssertEqual(attributes(of: rows[0])["Parent"], "tx1,tx2", "\(attributes(of: rows[0]))")
        XCTAssertEqual(attributes(of: rows[0])["Derives_from"], "d1,d2", "\(attributes(of: rows[0]))")
    }

    /// A Note is free text that may hold commas, so two lines' differing Notes are kept whole, never cut at a comma
    /// (review W8-5 SF2).
    func testDifferingNotesKeepEachWholeNote() async throws {
        let rows = try await rows(of: "misc_feature", importing: [
            "chrT\ttest\tmisc_feature\t101\t200\t.\t+\t.\tID=n1;Note=binds X%2C Y",
            "chrT\ttest\tmisc_feature\t301\t400\t.\t+\t.\tID=n1;Note=binds Z%2C Y",
        ], file: "notes.gff3")

        XCTAssertEqual(rows.count, 1, "two lines with one ID are one row")
        XCTAssertEqual(attributes(of: rows[0])["Note"], "binds X, Y,binds Z, Y", "\(attributes(of: rows[0]))")
    }

    // MARK: - Other attributes

    /// An attribute that is not a list and differs between lines (Target) describes one part, so the row holds none.
    /// One that only some lines hold is not the same on every line either. Name, which both hold, stays.
    func testADifferingAttributeThatIsNotAListIsLeftOut() async throws {
        let parts = try await rows(of: "match_part", importing: [
            "chrT\ttest\tmatch_part\t101\t200\t.\t+\t.\tID=hit1;Name=est1;Target=est1 1 100 +;product=P",
            "chrT\ttest\tmatch_part\t301\t400\t.\t+\t.\tID=hit1;Name=est1;Target=est1 101 200 +",
        ], file: "target.gff3")

        XCTAssertEqual(parts.count, 1, "two lines with one ID are one row")
        let row = try XCTUnwrap(parts.first)
        let merged = attributes(of: row)
        XCTAssertNil(merged["Target"], "each line's Target names one part. \(merged)")
        XCTAssertNil(merged["product"], "only the first line holds product. \(merged)")
        XCTAssertEqual(merged["Name"], "est1", "\(merged)")
        XCTAssertEqual(merged["ID"], "hit1", "\(merged)")
        XCTAssertEqual(row.name, "est1")
    }
}
