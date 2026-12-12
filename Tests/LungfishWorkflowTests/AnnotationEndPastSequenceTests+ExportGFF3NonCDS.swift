// AnnotationEndPastSequenceTests+ExportGFF3NonCDS.swift - The GFF3 export of a gene or mRNA across a circular origin
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane GFF3EXPORT2, backlog B1 of the BIO review of lane GFF3EXPORT. `AnnotationDatabaseGFFExporter` wrote a row that is
// not a CDS as one line from its lowest start to its highest end. For a gene, mRNA or misc_feature across the origin of a
// circular record (HBV, a plasmid) that line named the whole record, or for an intron across the origin the bases between
// its exons, and a bundle merge, which builds the merged bundle from this export, stored that span. The record is the
// 5,000 bases of `ExtractTopologyAllRoutesTests.bases`. Every line, block and base string here was counted by a Python
// script that uses no LGE code (`build/lane/recount_b1.py` of the lane, quoted in its report), and the base strings equal
// the hand counts `acrossTheOrigin`, `plusTranscript` and `minusTranscript`.
//
// Lane GFF3EXPORT3, finding F1 of lane GFF3EXPORT2. The export still writes a row whose parts do not cross the origin as
// one line from its start to its end, with its location text, so the output iVar, Viral Recon and the sidecar read does
// not move. A bundle merge stored that line as one part, so a GenBank mRNA `join(101..200,301..400)` with no exon children
// held its intron and Extract gave the intron's bases. The GFF3 import now builds such a row's parts from the text. The
// bases of `linearTranscript` were counted by `build/lane/recount_f1.py` of that lane (the generator's LCG, no LGE code).

import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension AnnotationEndPastSequenceTests {

    /// The reverse complement of `ExtractTopologyAllRoutesTests.acrossTheOrigin`, the minus misc_feature read 5' to 3'
    /// (the recount).
    static let minusAcrossTheOrigin = "TCACACGTTGGGCGCGCTAAC"

    /// The 200 bases of txLinear `join(101..200,301..400)`, 101..200 then 301..400, without the intron 201..300 (the
    /// recount of lane GFF3EXPORT3).
    static let linearTranscript = "TGGTCAAGACTATGGTGTGACAGCCTTCATCGGCATGTCCTGTTAACGGCTGAGTGAGGCTAGCGCCCGGCCCGGGTAATTATGG"
        + "TATCAGCTGCGCCTCAAAGATAAATGCAGTTCTTCTTGGGCCAAGAACTTCATTACACTGCCCGCACACAGTTCCTCAGTGTAGAGTTCTGTTCCACGCATT"
        + "CAGACCATCAGCT"

    /// The record of lane C-TOPO with, beside its gene `join(4990..5000,1..10)`, a plus and a minus mRNA whose intron
    /// spans the origin, a minus misc_feature across the origin and a plus mRNA that does not cross it.
    static func genBankNonCDSAcrossOrigin() -> String {
        ExtractTopologyAllRoutesTests.genBankText().replacingOccurrences(
            of: "                     /gene=\"geneA\"\n",
            with: "                     /gene=\"geneA\"\n"
                + "     mRNA            join(4801..4900,101..200)\n                     /gene=\"txPlus\"\n"
                + "     mRNA            complement(join(4801..4900,101..200))\n                     /gene=\"txMinus\"\n"
                + "     misc_feature    complement(join(4990..5000,1..10))\n                     /gene=\"miscM\"\n"
                + "     mRNA            join(101..200,301..400)\n                     /gene=\"txLinear\"\n"
        )
    }

    /// Each feature of `genBankNonCDSAcrossOrigin`, by its gene pair: its lines (start, end, strand, phase) in file
    /// order, its parts 0-based in text order, and its bases 5' to 3' (the recount).
    static let nonCDSExpectations: [(gene: String, lines: [[String]], parts: [[Int]], bases: String)] = [
        ("geneA", [["4990", "5000", "+", "."], ["1", "10", "+", "."]], [[4989, 5000], [0, 10]],
         ExtractTopologyAllRoutesTests.acrossTheOrigin),
        ("txPlus", [["4801", "4900", "+", "."], ["101", "200", "+", "."]], [[4800, 4900], [100, 200]],
         AnnotationEndPastSequenceTests.plusTranscript),
        ("txMinus", [["4801", "4900", "-", "."], ["101", "200", "-", "."]], [[4800, 4900], [100, 200]],
         AnnotationEndPastSequenceTests.minusTranscript),
        ("miscM", [["4990", "5000", "-", "."], ["1", "10", "-", "."]], [[4989, 5000], [0, 10]], minusAcrossTheOrigin),
    ]

    // MARK: - Helpers

    /// The database the GenBank import builds from `genBankNonCDSAcrossOrigin`, as a GenBank bundle stores it.
    func genBankNonCDSDatabase() async throws -> AnnotationDatabase {
        let url = root.appendingPathComponent("non-cds.gb"), bed = root.appendingPathComponent("non-cds.bed")
        try Self.genBankNonCDSAcrossOrigin().write(to: url, atomically: true, encoding: .utf8)
        _ = try await NativeBundleBuilder().convertGenBankToBED(from: url, to: bed)
        let databaseURL = root.appendingPathComponent("non-cds.db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: databaseURL)
        return try AnnotationDatabase(url: databaseURL)
    }

    /// The lines among `lines` whose column 9 holds `pair`, as start, end, strand and phase, in file order, with the ID
    /// each line names.
    func featureLines(_ lines: [[String]], holding pair: String) -> (lines: [[String]], ids: Set<String>) {
        let held = lines.filter { $0.count == 9 && $0[8].split(separator: ";").contains(Substring(pair)) }
        let ids = held.map { line in
            line[8].split(separator: ";").first { $0.hasPrefix("ID=") }.map(String.init) ?? ""
        }
        return (held.map { [$0[3], $0[4], $0[6], $0[7]] }, Set(ids))
    }

    /// The row of `database` whose pairs hold `gene=<gene>`.
    func row(gene: String, in database: AnnotationDatabase) throws -> AnnotationDatabaseRecord {
        try XCTUnwrap(database.query(limit: 1000).first {
            ($0.attributes ?? "").split(separator: ";").contains(Substring("gene=\(gene)"))
        }, "no row holds gene=\(gene)")
    }

    /// The parts of `record` as every reader reads them (`toAnnotation()`), 0-based, in order.
    func parts(of record: AnnotationDatabaseRecord) -> [[Int]] {
        record.toAnnotation().intervals.map { [$0.start, $0.end] }
    }

    /// The bases Extract gives for `record` on the circular record.
    func extractedBases(of record: AnnotationDatabaseRecord) throws -> String {
        try SequenceExtractor.extract(
            request: .defaultAnnotationRequest(for: record.toAnnotation(), isCircular: true),
            sequenceProvider: ExtractTopologyAllRoutesTests.provider, chromosomeLength: 5000
        ).nucleotideSequence
    }

    /// The bundle a merge builds from the export of `database`: the export is the merged bundle's annotation file, on the
    /// same circular record (`ReferenceBundleMergeService+Sources.swift`, the leaf export).
    func mergedBundle(from database: AnnotationDatabase, named name: String) async throws -> URL {
        let url = root.appendingPathComponent("\(name)-export.gff3")
        try AnnotationDatabaseGFFExporter.export(database: database, to: url)
        return try await build("\(name).gff3", try String(contentsOf: url, encoding: .utf8), circular: true)
    }

    // MARK: - The export

    /// Each part of a gene, mRNA or misc_feature across the origin is its own line, in the order of its location text and
    /// with one ID on every line, so a reader joins the lines into one feature. A plus mRNA that does not cross the origin
    /// keeps its one line from its start to its end. At the base geneA and miscM wrote one line 1..5,000, and txPlus and
    /// txMinus one line 101..4,900, the bases between their exons.
    func testTheExportOfAGeneOrMRNAAcrossTheOriginWritesEachPartAsALine() async throws {
        let lines = try exportedLines(of: try await genBankNonCDSDatabase())
        for expected in Self.nonCDSExpectations {
            let written = featureLines(lines, holding: "gene=\(expected.gene)")
            XCTAssertEqual(written.lines, expected.lines, "\(expected.gene), lines")
            XCTAssertEqual(written.ids.count, 1, "\(expected.gene), one ID on every line: \(written.ids)")
            XCTAssertFalse(written.ids.contains(""), "\(expected.gene), every line names its ID")
        }
        XCTAssertEqual(featureLines(lines, holding: "gene=txLinear").lines, [["101", "400", "+", "."]], "txLinear, one line")
    }

    /// The GFF3 probe's mRNAs txC and txD, whose intron spans the origin, write their exons' parts as two lines, 4,801..4,900
    /// and then 101..200. At the base each wrote one line 1..5,000.
    func testTheExportOfAGFF3MRNAAcrossTheOriginWritesEachPartAsALine() async throws {
        let bundle = try await build("probe.gff3", Self.acrossOriginProbe, circular: true)
        let lines = try exportedLines(of: try database(in: bundle))
        let plus = featureLines(lines, holding: "ID=txC"), minus = featureLines(lines, holding: "ID=txD")
        XCTAssertEqual(plus.lines, [["4801", "4900", "+", "."], ["101", "200", "+", "."]], "txC, lines")
        XCTAssertEqual(minus.lines, [["4801", "4900", "-", "."], ["101", "200", "-", "."]], "txD, lines")
    }

    // MARK: - Through a bundle merge

    /// A bundle merge exports the GenBank bundle's rows and builds the merged bundle from that file. Each gene, mRNA and
    /// misc_feature across the origin comes back as one row with its parts, its location text and its span unchanged,
    /// and Extract gives the bases of the recount. At the base the merged rows had one part from the exported line.
    func testAGenBankGeneAndMRNAAcrossTheOriginKeepTheirPartsThroughABundleMerge() async throws {
        let source = try await genBankNonCDSDatabase()
        let merged = try database(in: try await mergedBundle(from: source, named: "merged-genbank"))
        for expected in Self.nonCDSExpectations {
            let before = try row(gene: expected.gene, in: source), after = try row(gene: expected.gene, in: merged)
            XCTAssertEqual(parts(of: before), expected.parts, "\(expected.gene), the leaf's parts")
            XCTAssertEqual(parts(of: after), expected.parts, "\(expected.gene), the merged row's parts")
            XCTAssertEqual([after.start, after.end], [before.start, before.end], "\(expected.gene), span")
            XCTAssertEqual(after.toAnnotation().qualifiers[GenBankReader.rawLocationQualifierKey]?.firstValue,
                           before.toAnnotation().qualifiers[GenBankReader.rawLocationQualifierKey]?.firstValue,
                           "\(expected.gene), location text")
            XCTAssertEqual(try extractedBases(of: after), expected.bases, "\(expected.gene), Extract of the merged row")
        }
    }

    /// The GFF3 probe's mRNAs through a bundle merge keep one part for each exon, in reading order, and Extract gives the
    /// two exons without the intron, as the leaf does. At the base the merged rows were one part 101..4,900 or 1..5,000.
    func testAGFF3MRNAAcrossTheOriginKeepsItsPartsThroughABundleMerge() async throws {
        let leaf = try await build("probe.gff3", Self.acrossOriginProbe, circular: true)
        let merged = try await mergedBundle(from: try database(in: leaf), named: "merged-probe")
        for (name, bases) in [("txC", Self.plusTranscript), ("txD", Self.minusTranscript)] {
            let before = try record(name, in: leaf), after = try record(name, in: merged)
            XCTAssertEqual(parts(of: before), [[4800, 4900], [100, 200]], "\(name), the leaf's parts")
            XCTAssertEqual(parts(of: after), [[4800, 4900], [100, 200]], "\(name), the merged row's parts")
            XCTAssertEqual(try extractedBases(of: after), bases, "\(name), Extract of the merged row")
        }
    }

    // MARK: - A row of several parts that do not cross the origin (lane GFF3EXPORT3)

    /// txLinear, a GenBank mRNA `join(101..200,301..400)` with no exon children, leaves the leaf as one line 101..400 that
    /// keeps its location text, and the merge builds its row from that text: the parts 100..200 and 300..400 (0-based,
    /// counted from the text by hand), its span and text unchanged, and Extract gives the 200 bases of the recount. At the
    /// base the merged row was one part `[[100, 400]]`, and Extract gave 300 bases, the intron 201..300 among them.
    func testAGenBankMRNAOfTwoPartsKeepsThemThroughABundleMerge() async throws {
        let source = try await genBankNonCDSDatabase()
        let lines = try exportedLines(of: source)
        XCTAssertEqual(featureLines(lines, holding: "gene=txLinear").lines, [["101", "400", "+", "."]], "txLinear, the export is unchanged")
        let merged = try database(in: try await mergedBundle(from: source, named: "merged-linear"))
        let before = try row(gene: "txLinear", in: source), after = try row(gene: "txLinear", in: merged)
        XCTAssertEqual(parts(of: before), [[100, 200], [300, 400]], "txLinear, the leaf's parts")
        XCTAssertEqual(parts(of: after), [[100, 200], [300, 400]], "txLinear, the merged row's parts")
        XCTAssertEqual([after.start, after.end], [100, 400], "txLinear, span")
        XCTAssertEqual(after.toAnnotation().qualifiers[GenBankReader.rawLocationQualifierKey]?.firstValue,
                       "join(101..200,301..400)", "txLinear, location text")
        XCTAssertEqual(Self.linearTranscript.count, 200, "the recount")
        XCTAssertEqual(try extractedBases(of: after), Self.linearTranscript, "txLinear, Extract of the merged row")
    }

    /// A bundle merged by an earlier build stored geneA, txPlus and txLinear as one part with their location text, so
    /// merging it again exports each as one line with that text. The import builds each row's parts from the text, in its
    /// order, so a second merge with this build puts them back. At the base each stayed one part.
    func testALineAnEarlierMergeWroteGetsItsPartsBackFromItsText() async throws {
        let text = "##gff-version 3\n"
            + "topo\t.\tgene\t1\t5000\t.\t+\t.\tID=geneA;Name=geneA;_lf_raw_genbank_location=join(4990..5000%2C1..10)\n"
            + "topo\t.\tmRNA\t101\t4900\t.\t+\t.\tID=txPlus;Name=txPlus;_lf_raw_genbank_location=join(4801..4900%2C101..200)\n"
            + "topo\t.\tmRNA\t101\t400\t.\t+\t.\tID=txLinear;Name=txLinear;_lf_raw_genbank_location=join(101..200%2C301..400)\n"
        let bundle = try await build("earlier-merge.gff3", text, circular: true)
        let expected: [(String, [[Int]], String)] = [
            ("geneA", [[4989, 5000], [0, 10]], ExtractTopologyAllRoutesTests.acrossTheOrigin),
            ("txPlus", [[4800, 4900], [100, 200]], Self.plusTranscript),
            ("txLinear", [[100, 200], [300, 400]], Self.linearTranscript),
        ]
        for (name, parts, bases) in expected {
            let row = try record(name, in: bundle)
            XCTAssertEqual(self.parts(of: row), parts, "\(name), parts")
            XCTAssertEqual(try extractedBases(of: row), bases, "\(name), Extract")
        }
    }

    /// A one-line mRNA from a file another tool wrote keeps no location text, and it stays one part 101..400 on a linear
    /// and on a circular record, as before. So does a line whose text names parts that do not reach both of its ends.
    func testAOneLineGFF3RowWithNoTextThatNamesItsPartsStaysOnePart() async throws {
        let text = "##gff-version 3\n"
            + "topo\tother\tmRNA\t101\t400\t.\t+\t.\tID=txOther;Name=txOther\n"
            + "topo\tother\tmRNA\t101\t400\t.\t+\t.\tID=txShort;Name=txShort;_lf_raw_genbank_location=join(101..200%2C301..350)\n"
        for circular in [false, true] {
            let bundle = try await build("other.gff3", text, circular: circular)
            for name in ["txOther", "txShort"] {
                XCTAssertEqual(parts(of: try record(name, in: bundle)), [[100, 400]], "\(name), circular \(circular)")
            }
        }
    }
}
