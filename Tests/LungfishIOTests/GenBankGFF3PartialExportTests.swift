// GenBankGFF3PartialExportTests.swift - A GFF3 partial CDS keeps its marks and its frame in a GenBank export
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane C-GFF3, row GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE (S1 by probe P-GFF3). A GFF3 CDS with `start_range=.,1`,
// `partial=true` and phase 1 exported as `CDS 1..25` with no `<` and no `/codon_start`, so the export read in frame 1
// (`DESLA*RI`) where the GFF3 CDS reads in frame 2 (`MKAWRNGF`). The three CDS lines are the probe's `cds.gff3`, on its
// 100-base `probe1`.
//
// Lane C-GFF3-IMPORT (BIO ruling 3 of the C-GFF3 review) adds a CDS on several GFF3 lines of one ID, whose import merge
// had dropped `start_range` and `end_range`, since the lines differ on them.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO

final class GenBankGFF3PartialExportTests: XCTestCase {
    /// The probe's `seq.fa`.
    private static let bases =
        "GATGAAAGCTTGGCGTAACGGATTCACGTAATGGGCCATCACCAAGGTGAACCGTTCGACTTGACCAAGTAATTCCGCCACAGTTTGCCGAACTGCATGG"

    /// The probe's three CDS lines: a plus CDS partial at its start with phase 1, a plus CDS partial at its end with
    /// phase 0, and a minus CDS partial at its high end (its 5' end) with phase 2.
    private static let cds1 = "probe1\tprobe\tCDS\t1\t25\t.\t+\t1\t"
        + "ID=cds1;Name=cds1;product=probe protein cds1;start_range=.,1;partial=true"
    private static let cds2 = "probe1\tprobe\tCDS\t31\t60\t.\t+\t0\t"
        + "ID=cds2;Name=cds2;product=probe protein cds2;end_range=60,.;partial=true"
    private static let cds3 = "probe1\tprobe\tCDS\t69\t100\t.\t-\t2\t"
        + "ID=cds3;Name=cds3;product=probe protein cds3;end_range=100,.;partial=true"

    private static let qualifierIndent = String(repeating: " ", count: 21)

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("genbank-gff3-partial-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - The probe's three cases, through a bundle's annotation database

    /// cds1. The partial start prints `<`, phase 1 is `/codon_start=2`, and the export read back translates as the GFF3
    /// CDS does.
    func testAFivePrimePartialCDSWithPhaseOneKeepsItsMarkAndFrame() async throws {
        let export = try await exportFromBundle([Self.cds1])
        XCTAssertEqual(export.locations, ["<1..25"], "the partial start keeps its mark:\n\(export.text)")
        XCTAssertEqual(export.codonStarts, ["2"], "phase 1 is codon_start 2:\n\(export.text)")
        XCTAssertEqual(translate(export.source[0]), "MKAWRNGF", "the GFF3 CDS reads in frame 2")
        XCTAssertEqual(translate(try XCTUnwrap(export.reread.first)), "MKAWRNGF", "the export reads as the GFF3 CDS")
    }

    /// cds3. A minus CDS partial at its 5' end, its high coordinate, prints `>` there, and phase 2 is `/codon_start=3`.
    func testAMinusPartialCDSWithPhaseTwoKeepsItsMarkAndFrame() async throws {
        let export = try await exportFromBundle([Self.cds3])
        XCTAssertEqual(export.locations, ["complement(69..>100)"], "the partial 5' end keeps its mark:\n\(export.text)")
        XCTAssertEqual(export.codonStarts, ["3"], "phase 2 is codon_start 3:\n\(export.text)")
        XCTAssertEqual(translate(export.source[0]), "MQFGKLWRNY", "the GFF3 CDS reads from its third base")
        XCTAssertEqual(translate(try XCTUnwrap(export.reread.first)), "MQFGKLWRNY", "the export reads as the GFF3 CDS")
    }

    /// cds2. A plus CDS partial at its 3' end prints `>`, and phase 0 is `/codon_start=1`.
    func testAThreePrimePartialCDSKeepsItsMark() async throws {
        let export = try await exportFromBundle([Self.cds2])
        XCTAssertEqual(export.locations, ["31..>60"], "the partial end keeps its mark:\n\(export.text)")
        XCTAssertEqual(export.codonStarts, ["1"], "phase 0 is codon_start 1:\n\(export.text)")
        XCTAssertEqual(translate(try XCTUnwrap(export.reread.first)), "MGHHQGEPFD")
    }

    // MARK: - The GFF3 file read directly

    /// The same three lines read by `GFF3Reader` (the route of a GFF3 file converted to GenBank), which splits the range
    /// values at their comma, export the same marks and frames.
    func testTheGFF3ReaderRouteExportsTheSameMarksAndFrames() async throws {
        let gff = try writeGFF3([Self.cds1, Self.cds2, Self.cds3])
        let annotations = try await GFF3Reader().readAsAnnotations(from: gff)
        let export = try exportAndReread(annotations)
        XCTAssertEqual(export.locations, ["<1..25", "31..>60", "complement(69..>100)"], export.text)
        XCTAssertEqual(export.codonStarts, ["2", "1", "3"], export.text)
        XCTAssertEqual(export.reread.map(translate), ["MKAWRNGF", "MGHHQGEPFD", "MQFGKLWRNY"])
    }

    /// A two-part minus CDS marks its lowest start and its highest end, whichever part holds each, and prints the phase
    /// of its 5' part, the high one on minus.
    func testATwoPartMinusCDSMarksItsOuterCoordinates() throws {
        let cds = SequenceAnnotation(
            type: .cds, name: "j", chromosome: "probe1",
            intervals: [AnnotationInterval(start: 1, end: 5), AnnotationInterval(start: 7, end: 14, phase: 1)],
            strand: .reverse,
            qualifiers: ["start_range": AnnotationQualifier(".,2"), "end_range": AnnotationQualifier("14,.")]
        )
        let export = try exportAndReread([cds])
        XCTAssertEqual(export.locations, ["complement(join(<2..5,8..>14))"], export.text)
        XCTAssertEqual(export.codonStarts, ["2"], export.text)
        XCTAssertEqual(export.reread.first?.readingOrderIntervals.first?.phase, 1, "the reader puts it back on 8..14")
    }

    // MARK: - A CDS on several GFF3 lines (lane C-GFF3-IMPORT, BIO ruling 3 of the C-GFF3 review)

    /// NCBI writes a CDS of several parts as lines of one ID, with `start_range` on the line of the low end and
    /// `end_range` on the line of the high end. A part of 25 bases with phase 1 leaves 24 bases, 8 whole codons, so the
    /// next part has phase 0.
    private static let twoLinePlus = [
        "probe1\tprobe\tCDS\t1\t25\t.\t+\t1\tID=cdsm;Name=cdsm;start_range=.,1;partial=true",
        "probe1\tprobe\tCDS\t31\t60\t.\t+\t0\tID=cdsm;Name=cdsm;end_range=60,.;partial=true",
    ]

    /// The same shape on minus, in NCBI's order (the 5' part, the high one, first). The 5' part of 32 bases with phase 2
    /// leaves 30 bases, 10 whole codons, so the 3' part has phase 0. The marks follow coordinates and not ends.
    private static let twoLineMinus = [
        "probe1\tprobe\tCDS\t69\t100\t.\t-\t2\tID=cdsr;Name=cdsr;end_range=100,.;partial=true",
        "probe1\tprobe\tCDS\t31\t60\t.\t-\t0\tID=cdsr;Name=cdsr;start_range=.,31;partial=true",
    ]

    /// The merged row keeps `start_range` from the line of its low end and `end_range` from the line of its high end, so
    /// the export marks both, and keeps the 5' line's phase 1 as `/codon_start=2`.
    func testATwoLinePartialCDSKeepsTheMarkOfEachLine() async throws {
        let export = try await exportFromBundle(Self.twoLinePlus, rows: 1)
        XCTAssertEqual(export.locations, ["join(<1..25,31..>60)"], "each line's mark survives the merge:\n\(export.text)")
        XCTAssertEqual(export.codonStarts, ["2"], "phase 1 of the 5' line is codon_start 2:\n\(export.text)")
        XCTAssertEqual(translate(try XCTUnwrap(export.reread.first)), "MKAWRNGFMGHHQGEPFD", "the export reads as the GFF3 CDS")
    }

    /// On minus the low line holds `start_range` and the high line, the 5' one, holds `end_range` and phase 2.
    func testATwoLineMinusPartialCDSKeepsTheMarkOfEachLine() async throws {
        let export = try await exportFromBundle(Self.twoLineMinus, rows: 1)
        XCTAssertEqual(export.locations, ["complement(join(<31..60,69..>100))"], "each line's mark survives:\n\(export.text)")
        XCTAssertEqual(export.codonStarts, ["3"], "phase 2 of the 5' line is codon_start 3:\n\(export.text)")
        XCTAssertEqual(translate(try XCTUnwrap(export.reread.first)), "MQFGKLWRNYVERFTLVMAH", "the export reads as the GFF3 CDS")
    }

    /// A CDS of two lines with no range attribute merges as before the lane, byte for byte: the lines agree on ID and
    /// Name, join their Dbxref values, drop the exon_number and column-8 phase they differ on, and store the 5' phase.
    func testATwoLineCDSWithNoRangesMergesAsBefore() async throws {
        let rows = try await importRows([
            "probe1\tprobe\tCDS\t1\t25\t.\t+\t1\tID=cdsb;Name=cdsb;Dbxref=GeneID:1;exon_number=1",
            "probe1\tprobe\tCDS\t31\t60\t.\t+\t0\tID=cdsb;Name=cdsb;Dbxref=GeneID:2;exon_number=2",
        ])
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.attributes, "Dbxref=GeneID:1%2CGeneID:2;ID=cdsb;Name=cdsb;lungfish_cds_phase=1")
        XCTAssertEqual([row.start, row.end, row.blockCount], [0, 60, 2])
        XCTAssertEqual([row.blockSizes, row.blockStarts], ["25,30", "0,30"])
    }

    /// The GFF3 export of a merged row (`GFF3Writer`, the route of `lungfish-cli bundle export-gff3`) writes one line a
    /// part and puts each range on the line of the coordinate it names, as NCBI wrote it, and the file imports back to
    /// the same marks. A range on every part line would tell a reader that reads each line alone that the inner ends
    /// are partial too.
    func testTheGFF3ExportOfAMergedPartialCDSPutsEachRangeOnItsLine() async throws {
        let rows = try await importRows(Self.twoLinePlus + Self.twoLineMinus)
        XCTAssertEqual(rows.count, 2)
        let url = folder.appendingPathComponent("export.gff3")
        try await GFF3Writer.write(rows.map { $0.toAnnotation() }, to: url)
        let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { $0.components(separatedBy: "\t") }
        func rangeKeys(_ line: [String]) -> [String] {
            line[8].components(separatedBy: ";").compactMap { $0.components(separatedBy: "=").first }
                .filter { $0 == "start_range" || $0 == "end_range" }.sorted()
        }
        let placed = lines.map { "\($0[3])..\($0[4]) \($0[6]) " + rangeKeys($0).joined(separator: ",") }.sorted()
        XCTAssertEqual(placed, [
            "1..25 + start_range", "31..60 + end_range", "31..60 - start_range", "69..100 - end_range",
        ], lines.map { $0.joined(separator: "\t") }.joined(separator: "\n"))

        let database = folder.appendingPathComponent("reimport.db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: url, outputURL: database)
        let reread = try AnnotationDatabase(url: database).query(limit: Int.max).map { $0.toAnnotation() }
        XCTAssertEqual(try exportAndReread(reread).locations, ["join(<1..25,31..>60)", "complement(join(<31..60,69..>100))"])
    }

    /// A CDS of three lines, the common shape of a multi-exon CDS: the middle line holds neither range, the merge keeps
    /// both ends, and `GFF3Writer` writes `start_range` on the first line, `end_range` on the last and neither on the middle one.
    func testAThreeLinePartialCDSKeepsBothMarksAndTheMiddleLineWritesNone() async throws {
        let lines = [
            "probe1\tprobe\tCDS\t1\t25\t.\t+\t1\tID=cdst;Name=cdst;start_range=.,1;partial=true",
            "probe1\tprobe\tCDS\t31\t45\t.\t+\t0\tID=cdst;Name=cdst;partial=true",
            "probe1\tprobe\tCDS\t51\t60\t.\t+\t0\tID=cdst;Name=cdst;end_range=60,.;partial=true",
        ]
        let export = try await exportFromBundle(lines, rows: 1)
        XCTAssertEqual(export.locations, ["join(<1..25,31..45,51..>60)"], export.text)
        XCTAssertEqual(export.codonStarts, ["2"], export.text)
        let url = folder.appendingPathComponent("three-line.gff3")
        try await GFF3Writer.write(try await importRows(lines).map { $0.toAnnotation() }, to: url)
        let placed = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }.map { $0.components(separatedBy: "\t") }
            .map { "\($0[3])..\($0[4]) " + ($0[8].contains("start_range") ? "S" : "") + ($0[8].contains("end_range") ? "E" : "") }
            .sorted()
        XCTAssertEqual(placed, ["1..25 S", "31..45 ", "51..60 E"])
    }

    /// `start_range` on a line that does not hold the row's lowest start marks nothing, so no `<` appears mid-join; the
    /// `end_range` on the line of the highest end is kept.
    func testARangeOnALineThatDoesNotHoldItsCoordinateMarksNothing() async throws {
        let export = try await exportFromBundle([
            "probe1\tprobe\tCDS\t1\t25\t.\t+\t1\tID=cdsx;Name=cdsx;partial=true",
            "probe1\tprobe\tCDS\t31\t60\t.\t+\t0\tID=cdsx;Name=cdsx;start_range=.,31;end_range=60,.;partial=true",
        ], rows: 1)
        XCTAssertEqual(export.locations, ["join(1..25,31..>60)"], export.text)
        XCTAssertEqual(export.codonStarts, ["2"], export.text)
    }

    // MARK: - Rows the change leaves alone

    /// A row that holds no phase and no partial marks prints the feature lines it printed before the lane, byte for
    /// byte: a CDS row a BED file stored with no `codon_start`, a two-block minus mRNA and a gene.
    func testARowWithNoPhaseAndNoPartialMarksExportsAsBefore() throws {
        let rows = [
            AnnotationDatabaseRecord(
                rowID: 1, name: "g1", type: "gene", chromosome: "probe1", start: 0, end: 60, strand: "+",
                attributes: "gene=g1"
            ),
            AnnotationDatabaseRecord(
                rowID: 2, name: "c1", type: "CDS", chromosome: "probe1", start: 30, end: 60, strand: "+",
                attributes: "gene=g1;product=p1;translation=MGHHQGEPFD"
            ),
            AnnotationDatabaseRecord(
                rowID: 3, name: "m2", type: "mRNA", chromosome: "probe1", start: 62, end: 100, strand: "-",
                attributes: "gene=g2", blockCount: 2, blockSizes: "8,20", blockStarts: "0,18"
            ),
        ]
        let text = try format(rows.map { $0.toAnnotation() })
        let features = text.components(separatedBy: "\n")
            .drop(while: { !$0.hasPrefix("FEATURES") })
            .prefix(while: { !$0.hasPrefix("ORIGIN") })
        let expected = [
            "FEATURES             Location/Qualifiers",
            "     gene            1..60",
            "                     /gene=\"g1\"",
            "     CDS             31..60",
            "                     /gene=\"g1\"",
            "                     /product=\"p1\"",
            "                     /translation=\"MGHHQGEPFD\"",
            "     mRNA            complement(join(63..70,81..100))",
            "                     /gene=\"g2\"",
        ]
        XCTAssertEqual(Array(features), expected)
    }

    /// A partial CDS read from GenBank keeps its location text and its one `/codon_start`, and gains no second one.
    func testAGenBankPartialCDSKeepsItsTextAndOneCodonStart() throws {
        let url = folder.appendingPathComponent("read.gb")
        try [
            "LOCUS       probe1                   100 bp    DNA     linear   UNK 01-JAN-2024",
            "FEATURES             Location/Qualifiers",
            "     CDS             <1..25",
            "                     /codon_start=2",
            "                     /product=\"probe protein cds1\"",
            "ORIGIN",
            "        1 \(Self.bases.lowercased())",
            "//",
            "",
        ].joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        let read = try XCTUnwrap(try GenBankReader(url: url).readAllSync().first).annotations.filter { $0.type == .cds }
        let export = try exportAndReread(read)
        XCTAssertEqual(export.locations, ["<1..25"], export.text)
        XCTAssertEqual(export.text.components(separatedBy: "/codon_start").count - 1, 1, export.text)
        XCTAssertEqual(translate(try XCTUnwrap(export.reread.first)), "MKAWRNGF")
    }

    // MARK: - Helpers

    private struct Export {
        /// The CDS annotations handed to the writer.
        let source: [SequenceAnnotation]
        /// The GenBank text the writer printed.
        let text: String
        /// The location of each CDS line, in file order.
        let locations: [String]
        /// The value of each `/codon_start` line, in file order.
        let codonStarts: [String]
        /// The CDS features `GenBankReader` reads back from the text.
        let reread: [SequenceAnnotation]
    }

    private func writeGFF3(_ lines: [String]) throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).gff3")
        try (["##gff-version 3", "##sequence-region probe1 1 100"] + lines + [""]).joined(separator: "\n")
            .write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The export of `lines` as a reference bundle stores them, the route of `lungfish-cli bundle create` and then
    /// `lungfish-cli convert <bundle> --to-format genbank --include-annotations`: the annotation database
    /// `createFromGFF3` builds, `AnnotationDatabaseRecord.toAnnotation()` and `GenBankWriter`.
    /// `rows` is the number of rows the database holds, one a line unless lines of one ID merge.
    private func exportFromBundle(_ lines: [String], rows count: Int? = nil) async throws -> Export {
        let rows = try await importRows(lines)
        XCTAssertEqual(rows.count, count ?? lines.count)
        return try exportAndReread(rows.map { $0.toAnnotation() })
    }

    /// The rows the annotation database that `createFromGFF3` builds from `lines` holds.
    private func importRows(_ lines: [String]) async throws -> [AnnotationDatabaseRecord] {
        let database = folder.appendingPathComponent("\(UUID().uuidString).db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: try writeGFF3(lines), outputURL: database)
        return try AnnotationDatabase(url: database).query(limit: Int.max)
    }

    private func format(_ annotations: [SequenceAnnotation]) throws -> String {
        let record = GenBankRecord(
            sequence: try Sequence(name: "probe1", alphabet: .dna, bases: Self.bases),
            annotations: annotations,
            locus: LocusInfo(name: "probe1", length: Self.bases.count, moleculeType: .dna, topology: .linear, date: "01-JAN-2024")
        )
        return GenBankWriter(url: URL(fileURLWithPath: "/dev/null")).format(record)
    }

    private func exportAndReread(_ annotations: [SequenceAnnotation]) throws -> Export {
        let cds = annotations.filter { $0.type == .cds }.sorted { $0.start < $1.start }
        let text = try format(cds)
        let lines = text.components(separatedBy: "\n")
        let cdsPrefix = "     CDS             "
        let codonPrefix = Self.qualifierIndent + "/codon_start="
        let url = folder.appendingPathComponent("\(UUID().uuidString).gb")
        try text.write(to: url, atomically: true, encoding: .utf8)
        let reread = try XCTUnwrap(try GenBankReader(url: url).readAllSync().first).annotations.filter { $0.type == .cds }
        return Export(
            source: cds,
            text: text,
            locations: lines.filter { $0.hasPrefix(cdsPrefix) }.map { String($0.dropFirst(cdsPrefix.count)) },
            codonStarts: lines.filter { $0.hasPrefix(codonPrefix) }.map {
                String($0.dropFirst(codonPrefix.count)).replacingOccurrences(of: "\"", with: "")
            },
            reread: reread
        )
    }

    private func translate(_ cds: SequenceAnnotation) -> String? {
        TranslationEngine.translateCDS(annotation: cds, sequenceProvider: { start, end in
            guard start >= 0, start <= end, end <= Self.bases.count else { return nil }
            return String(Self.bases.dropFirst(start).prefix(end - start))
        })?.protein
    }
}
