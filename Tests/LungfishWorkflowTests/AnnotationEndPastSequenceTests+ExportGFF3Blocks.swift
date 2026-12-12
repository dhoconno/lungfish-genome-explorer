// AnnotationEndPastSequenceTests+ExportGFF3Blocks.swift - A row of several blocks with no location text, exported and merged
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane GFF3EXPORT4, backlog B1 of the BIO review GFF3EXPORT-2. `AnnotationDatabaseGFFExporter` writes a row that is not a
// CDS, and whose parts do not cross the origin, as one line from its start to its end. Lane GFF3EXPORT3 gave the GFF3
// import the parts of such a line from the location text it keeps (`_lf_raw_genbank_location`), but a row of several
// blocks that holds no text, as a BED12 feature or a GFF3 feature of several lines of one ID with no exon children
// stores, left a bundle merge as one part from its start to its end, and Extract gave the bases between its blocks with
// no words. The blocks and spans here are counted by hand from the BED12 columns (start plus block start, plus block
// size), and the 200 bases of `linearTranscript` (101..200 then 301..400) are the recount of lane GFF3EXPORT3.
//
// Lane GFF3EXPORT5, Blockers 1 and 2 of the BIO review GFF3EXPORT-3. Lane GFF3EXPORT4 wrote those blocks under the
// GenBank key, which left out a row on neither strand and gave a merged row a location text its leaf does not hold, so
// Extract no longer read two parts at both ends of a circular record across the origin. The blocks now go in a pair of
// their own, `lungfish_blocks`, which the import reads and does not store.

import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension AnnotationEndPastSequenceTests {

    /// A BED12 leaf: txBed, a plus mRNA of two blocks 100..200 and 300..400 (0-based); txBedMinus, a minus mRNA of three
    /// blocks 600..650, 750..850 and 900..1,000 (both with the type column `createFromBED` reads after the twelve of BED12,
    /// as a GenBank bundle stores its rows); geneBed, a plain BED12 row of two blocks 1,500..1,600 and 1,800..1,900, which
    /// the import stores as a gene; and one, a row of one part 1,200..1,300.
    static let blocksBED = "topo\t100\t400\ttxBed\t0\t+\t100\t400\t0\t2\t100,100,\t0,200,\tmRNA\n"
        + "topo\t600\t1000\ttxBedMinus\t0\t-\t600\t1000\t0\t3\t50,100,100,\t0,150,300,\tmRNA\n"
        + "topo\t1200\t1300\tone\t0\t+\n"
        + "topo\t1500\t1900\tgeneBed\t0\t+\t1500\t1900\t0\t2\t100,100,\t0,300,\n"

    /// Each row of `blocksBED` of several blocks: its parts, 0-based and ascending, and for an mRNA its Extract length
    /// (the sum of its block sizes). Extract of a gene gives its whole span by design (`defaultAnnotationRequest` joins
    /// the parts of a CDS, mRNA or transcript only), so its parts are what a merge lost.
    static let blocksExpectations: [(name: String, parts: [[Int]], length: Int?)] = [
        ("txBed", [[100, 200], [300, 400]], 200),
        ("txBedMinus", [[600, 650], [750, 850], [900, 1000]], 250),
        ("geneBed", [[1500, 1600], [1800, 1900]], nil),
    ]

    /// Checks that the row `name` of `merged` has the parts and Extract of the same row of `leaf`, and the hand count.
    private func assertBlocksKept(_ name: String, parts expected: [[Int]], length: Int?, leaf: AnnotationDatabase,
                                  merged: AnnotationDatabase, route: String,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let before = try blocksRow(name, in: leaf), after = try blocksRow(name, in: merged)
        XCTAssertEqual(parts(of: before), expected, "\(name), the leaf's parts", file: file, line: line)
        XCTAssertEqual(parts(of: after), expected, "\(name), the parts after \(route)", file: file, line: line)
        XCTAssertEqual([after.start, after.end], [before.start, before.end], "\(name), span after \(route)", file: file, line: line)
        if let length {
            XCTAssertEqual(try extractedBases(of: before).count, length, "\(name), the leaf's Extract length", file: file, line: line)
            XCTAssertEqual(try extractedBases(of: after).count, length, "\(name), Extract length after \(route)", file: file, line: line)
        }
        XCTAssertEqual(try extractedBases(of: after), try extractedBases(of: before), "\(name), Extract after \(route)", file: file, line: line)
    }

    /// The row of `database` named `name`.
    private func blocksRow(_ name: String, in database: AnnotationDatabase) throws -> AnnotationDatabaseRecord {
        try XCTUnwrap(database.query(nameFilter: name).first { $0.name == name }, "no row named \(name)")
    }

    /// The database the BED import builds from `blocksBED`, with its type column, as a GenBank bundle stores its rows.
    private func blocksDatabase() throws -> AnnotationDatabase {
        let bed = root.appendingPathComponent("blocks.bed"), url = root.appendingPathComponent("blocks.db")
        try Self.blocksBED.write(to: bed, atomically: true, encoding: .utf8)
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: url)
        return try AnnotationDatabase(url: url)
    }

    /// A bundle merge exports a BED12 leaf and builds the merged bundle from that file. Each row of several blocks keeps
    /// them, its span and its bases, and txBed's are the 200 bases of the recount. At the base each merged row was one
    /// part from its start to its end, and Extract of an mRNA gave the bases between its blocks.
    func testABED12RowOfSeveralBlocksKeepsThemThroughABundleMerge() async throws {
        let leaf = try blocksDatabase()
        let merged = try database(in: try await mergedBundle(from: leaf, named: "merged-bed"))
        for expected in Self.blocksExpectations {
            try assertBlocksKept(expected.name, parts: expected.parts, length: expected.length, leaf: leaf, merged: merged,
                                 route: "a merge")
        }
        XCTAssertEqual(try extractedBases(of: try blocksRow("txBed", in: merged)), Self.linearTranscript, "txBed, the recount")
        XCTAssertEqual(parts(of: try blocksRow("one", in: merged)), [[1200, 1300]], "one, a row of one part")
    }

    /// A GFF3 leaf whose mRNA is two lines of one ID with no exon children stores one row of two blocks and no text. A
    /// bundle merge keeps both blocks, and Extract gives the 200 bases of the recount. At the base the merged row was one
    /// part 100..400.
    func testAGFF3RowOfSeveralLinesKeepsItsBlocksThroughABundleMerge() async throws {
        let text = "##gff-version 3\n"
            + "topo\ttest\tmRNA\t101\t200\t.\t+\t.\tID=txG;Name=txG\n"
            + "topo\ttest\tmRNA\t301\t400\t.\t+\t.\tID=txG;Name=txG\n"
        let leaf = try database(in: try await build("lines.gff3", text, circular: false))
        let merged = try database(in: try await mergedBundle(from: leaf, named: "merged-lines"))
        try assertBlocksKept("txG", parts: [[100, 200], [300, 400]], length: 200, leaf: leaf, merged: merged, route: "a merge")
        XCTAssertEqual(try extractedBases(of: try blocksRow("txG", in: merged)), Self.linearTranscript, "txG, the recount")
    }

    /// The keys of the stored attributes of `record` that carry blocks or a location text, sorted. A merged row should hold
    /// what its leaf holds: the blocks, and neither the export's pair nor a GenBank text its leaf does not keep.
    private func blockTextKeys(of record: AnnotationDatabaseRecord) -> [String] {
        let keys = ["lungfish_blocks", SequenceAnnotation.rawGenBankLocationQualifierKey]
        return (record.attributes ?? "").split(separator: ";").compactMap { pair in
            keys.first { pair.hasPrefix($0 + "=") }
        }.sorted()
    }

    /// A GFF3 mRNA of two lines of one ID on neither strand (`.`) stores one row of two blocks and no location text, and
    /// Extract gives its 200 bases. A bundle merge keeps both blocks and the same 200 bases. Before lane GFF3EXPORT5 the
    /// export wrote no pair for a row on neither strand, so the merged row was one part 100..400 and Extract gave 300
    /// bases (Blocker 1 of the BIO review GFF3EXPORT-3).
    func testAGFF3RowOfSeveralLinesOnNeitherStrandKeepsItsBlocksThroughABundleMerge() async throws {
        let text = "##gff-version 3\n"
            + "topo\ttest\tmRNA\t101\t200\t.\t.\t.\tID=txU;Name=txU\n"
            + "topo\ttest\tmRNA\t301\t400\t.\t.\t.\tID=txU;Name=txU\n"
        let leaf = try database(in: try await build("unstranded.gff3", text, circular: false))
        let merged = try database(in: try await mergedBundle(from: leaf, named: "merged-unstranded"))
        try assertBlocksKept("txU", parts: [[100, 200], [300, 400]], length: 200, leaf: leaf, merged: merged, route: "a merge")
        XCTAssertEqual(try extractedBases(of: try blocksRow("txU", in: merged)), Self.linearTranscript, "txU, the recount")
        XCTAssertEqual(try blocksRow("txU", in: merged).strand, ".", "txU, the strand after a merge")
        XCTAssertEqual(blockTextKeys(of: try blocksRow("txU", in: merged)), [], "txU, no stored pair after a merge")
    }

    /// A GFF3 on a circular record whose mRNA is two lines of one ID at both ends of the record, 4,991..5,000 and 1..10,
    /// with no exon children, stores two ascending parts and no location text. Extract reads them across the origin, the
    /// last 10 bases and then the first 10 (`SequenceExtractor.originJoinOfAscendingParts`, which reads only a row with no
    /// location text). A bundle merge keeps both parts, stores no text, and Extract gives the same 20 bases. In lane
    /// GFF3EXPORT4 the merged row held the text `join(1..10,4991..5000)`, so Extract read its parts ascending, the first 10
    /// bases and then the last 10 (Blocker 2 of the BIO review GFF3EXPORT-3). The 20 bases are the provider's own.
    func testAnMRNAOfTwoLinesAtBothEndsOfACircularRecordKeepsItsExtractThroughABundleMerge() async throws {
        let text = "##gff-version 3\n##sequence-region topo 1 5000\n"
            + "topo\ttest\tregion\t1\t5000\t.\t+\t.\tID=topo;Is_circular=true\n"
            + "topo\ttest\tmRNA\t4991\t5000\t.\t+\t.\tID=txO;Name=txO\n"
            + "topo\ttest\tmRNA\t1\t10\t.\t+\t.\tID=txO;Name=txO\n"
        let leaf = try database(in: try await build("origin-lines.gff3", text, circular: true))
        let merged = try database(in: try await mergedBundle(from: leaf, named: "merged-origin-lines"))
        let across = try XCTUnwrap(ExtractTopologyAllRoutesTests.provider("topo", 4990, 5000))
            + XCTUnwrap(ExtractTopologyAllRoutesTests.provider("topo", 0, 10))
        XCTAssertEqual(try extractedBases(of: try blocksRow("txO", in: leaf)), across, "txO, the leaf reads its parts across the origin")
        XCTAssertEqual(parts(of: try blocksRow("txO", in: merged)), [[0, 10], [4990, 5000]], "txO, the parts after a merge")
        XCTAssertEqual(blockTextKeys(of: try blocksRow("txO", in: merged)), [], "txO, no stored text after a merge")
        XCTAssertEqual(try extractedBases(of: try blocksRow("txO", in: merged)), across, "txO, Extract after a merge")
    }

    /// `bundle export-gff3` loads the bundle's annotations and writes them with `GFF3Writer`. A bundle built from that file
    /// keeps each BED12 row's blocks. The bundle build of a BED file reads its twelve columns, so every row is a gene, and
    /// Extract gives each row's span on both sides. Green at the base: a guard of the route a person exports with.
    func testABED12RowOfSeveralBlocksKeepsThemThroughBundleExportGFF3() async throws {
        let bundle = try await build("leaf.bed", Self.blocksBED, circular: false)
        let loaded = try AnnotationGFF3Export.loadBundleAnnotations(bundleURL: bundle)
        let url = root.appendingPathComponent("bundle-export.gff3")
        try await GFF3Writer.write(loaded.annotations, to: url, source: AnnotationGFF3Export.featureSource)
        let rebuilt = try await build("bundle-export.gff3", try String(contentsOf: url, encoding: .utf8), circular: false)
        let (leaf, after) = (try database(in: bundle), try database(in: rebuilt))
        for expected in Self.blocksExpectations {
            try assertBlocksKept(expected.name, parts: expected.parts, length: nil, leaf: leaf, merged: after,
                                 route: "bundle export-gff3")
        }
    }

    /// The leaf export writes each row as one line from its start to its end, as before, so the lines iVar, Viral Recon
    /// and the sidecar read do not move. A row of several blocks with no location text carries its blocks, ascending and
    /// with its strand in column 7, in the pair `lungfish_blocks`, which the import reads, and a row of one part keeps its
    /// column 9. The key is written out, not taken from `GFF3ExportIdentifiers`, since it is a file format: a rename would
    /// leave the files of earlier builds unread. Before lane GFF3EXPORT4 no line held the pair, and in it the blocks went
    /// under the GenBank key `_lf_raw_genbank_location`, inside `complement(...)` on the minus strand.
    func testTheExportOfARowOfSeveralBlocksWritesItsBlocksAsALocationText() async throws {
        let lines = try exportedLines(of: try blocksDatabase())
        let key = "lungfish_blocks="
        func row(_ name: String) -> (columns: [[String]], text: [String?]) {
            let held = lines.filter { $0.count == 9 && $0[8].split(separator: ";").contains(Substring("Name=\(name)")) }
            return (held.map { Array($0[0..<8]) }, held.map { line in
                line[8].split(separator: ";").first { $0.hasPrefix(key) }
                    .map { String($0.dropFirst(key.count)).removingPercentEncoding ?? "" }
            })
        }
        XCTAssertEqual(row("txBed").columns, [["topo", ".", "mRNA", "101", "400", ".", "+", "."]], "txBed, one line")
        XCTAssertEqual(row("txBed").text, ["join(101..200,301..400)"], "txBed, its blocks as a location text")
        XCTAssertEqual(row("txBedMinus").columns, [["topo", ".", "mRNA", "601", "1000", ".", "-", "."]], "txBedMinus, one line")
        XCTAssertEqual(row("txBedMinus").text, ["join(601..650,751..850,901..1000)"], "txBedMinus, its blocks")
        XCTAssertEqual(row("geneBed").columns, [["topo", ".", "gene", "1501", "1900", ".", "+", "."]], "geneBed, one line")
        XCTAssertEqual(row("geneBed").text, ["join(1501..1600,1801..1900)"], "geneBed, its blocks")
        XCTAssertEqual(row("one").columns, [["topo", ".", "gene", "1201", "1300", ".", "+", "."]], "one, one line")
        XCTAssertEqual(row("one").text, [nil], "one, a row of one part writes no text")
    }
}
