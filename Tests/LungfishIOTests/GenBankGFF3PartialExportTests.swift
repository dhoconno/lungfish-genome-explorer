// GenBankGFF3PartialExportTests.swift - A GFF3 partial CDS keeps its marks and its frame in a GenBank export
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane C-GFF3, row GENBANK-EXPORT-GFF3-PARTIAL-AS-COMPLETE (S1 by probe P-GFF3). A GFF3 CDS with `start_range=.,1`,
// `partial=true` and phase 1 exported as `CDS 1..25` with no `<` and no `/codon_start`, so the export read in frame 1
// (`DESLA*RI`) where the GFF3 CDS reads in frame 2 (`MKAWRNGF`). The three CDS lines are the probe's `cds.gff3`, on its
// 100-base `probe1`.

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
    private func exportFromBundle(_ lines: [String]) async throws -> Export {
        let database = folder.appendingPathComponent("\(UUID().uuidString).db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: try writeGFF3(lines), outputURL: database)
        let rows = try AnnotationDatabase(url: database).query(limit: Int.max)
        XCTAssertEqual(rows.count, lines.count)
        return try exportAndReread(rows.map { $0.toAnnotation() })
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
