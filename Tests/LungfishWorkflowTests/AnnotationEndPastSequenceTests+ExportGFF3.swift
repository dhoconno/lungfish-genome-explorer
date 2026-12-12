// AnnotationEndPastSequenceTests+ExportGFF3.swift - The GFF3 export of a CDS across a circular origin, line by line
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane GFF3EXPORT, Backlog B2 of the BIO review of lane GFF3ORIGIN (S1). The iVar `-g` file, the
// Viral Recon staging, the GFF3 beside a GenBank bundle and a bundle merge all write a database row through
// `AnnotationDatabaseGFFExporter`. It wrote a CDS across the origin as ascending lines and gave the 5' phase to the
// lowest line, which is the 3' part, so a tool that takes the codon position from column 8 (iVar) read both lines in the
// wrong frame. The record is the 5,000 bases of `ExtractTopologyAllRoutesTests.bases`. Every line, phase and protein here
// was counted by a Python script that uses no LGE code (the lane's `build/lane/recount.py`, quoted in its report). The
// phase of a line is the 5' phase less the coding bases before it in reading order, mod 3.

import LungfishCore
import LungfishIO
import LungfishTestSupport
import XCTest
@testable import LungfishWorkflow

extension AnnotationEndPastSequenceTests {

    /// The protein of cdsE, the plus spliced CDS of `splicedCDSProbe`, read 5' to 3' (the recount).
    static let splicedPlusProtein = "LNVQGRQHEQPLWMIRAD*TLIGGSRPTSPIYRMVKTMV*QPSSACPVNG*VRLAPGPGNYGISCA"

    /// The protein of cdsF, the minus spliced CDS of `splicedCDSProbe`, read 5' to 3' (the recount).
    static let splicedMinusProtein = "EAQLIP*LPGPGASLTQPLTGHADEGCHTIVLTIRYIGLVGRDPPISV*SARIIHRGCSC*RPCTL"

    /// The lines the export writes for cdsA and cdsB, each with the row's location text, as LGE reads such a file back.
    static let exportedAcrossOrigin = """
    ##gff-version 3
    topo\t.\tCDS\t4901\t5000\t.\t+\t1\tID=cdsA;Name=cdsA;_lf_raw_genbank_location=join(4901..5000%2C1..100)
    topo\t.\tCDS\t1\t100\t.\t+\t0\tID=cdsA;Name=cdsA;_lf_raw_genbank_location=join(4901..5000%2C1..100)
    topo\t.\tCDS\t4951\t5000\t.\t-\t0\tID=cdsB;Name=cdsB;_lf_raw_genbank_location=complement(join(4951..5000%2C1..50))
    topo\t.\tCDS\t1\t50\t.\t-\t2\tID=cdsB;Name=cdsB;_lf_raw_genbank_location=complement(join(4951..5000%2C1..50))

    """

    /// The probe's cdsA and cdsB as a GenBank record writes them across the origin, `/codon_start` less 1 being the 5'
    /// phase, in place of lane C-TOPO's gene.
    static func genBankAcrossOrigin() -> String {
        ExtractTopologyAllRoutesTests.genBankText().replacingOccurrences(
            of: "     gene            join(4990..5000,1..10)\n                     /gene=\"geneA\"\n",
            with: "     CDS             join(4901..5000,1..100)\n                     /gene=\"plusG\"\n"
                + "                     /codon_start=2\n"
                + "     CDS             complement(join(4951..5000,1..50))\n                     /gene=\"minusG\"\n"
                + "                     /codon_start=3\n"
        )
    }

    // MARK: - Helpers

    /// The bundle's annotation database.
    func database(in bundle: URL) throws -> AnnotationDatabase {
        let path = try XCTUnwrap(BundleManifest.load(from: bundle).annotations.first?.databasePath)
        return try AnnotationDatabase(url: bundle.appendingPathComponent(path))
    }

    /// The feature lines of `AnnotationDatabaseGFFExporter.export` of `database`, each split into its nine columns.
    func exportedLines(of database: AnnotationDatabase) throws -> [[String]] {
        let url = root.appendingPathComponent("export-\(UUID().uuidString).gff3")
        try AnnotationDatabaseGFFExporter.export(database: database, to: url)
        return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    /// The CDS lines among `lines` whose column 9 holds `pair`, as start, end, strand and phase, in file order.
    func cdsLines(_ lines: [[String]], holding pair: String) -> [[String]] {
        lines.filter { $0.count == 9 && $0[2] == "CDS" && $0[8].split(separator: ";").contains(Substring(pair)) }
            .map { [$0[3], $0[4], $0[6], $0[7]] }
    }

    /// The bases of one line from `cdsLines`, read on its strand.
    func lineBases(_ line: [String]) -> String {
        let bases = ExtractTopologyAllRoutesTests.provider("topo", (Int(line[0]) ?? 1) - 1, Int(line[1]) ?? 0) ?? ""
        return line[2] == "-" ? TranslationEngine.reverseComplement(bases) : bases
    }

    /// The protein a reader translates from the lines of one CDS: the lines 5' to 3', which is file order on plus and
    /// the reverse on minus, joined, less the 5' line's phase.
    func readerProtein(_ lines: [[String]]) -> String {
        let reading = lines.first?[2] == "-" ? Array(lines.reversed()) : lines
        return TranslationEngine.translate(reading.map(lineBases).joined(), offset: Int(reading.first?[3] ?? "") ?? 0)
    }

    /// What a reader that takes each line alone from its own phase translates (iVar's codon position), in file order.
    func linesAlone(_ lines: [[String]]) -> [String] {
        lines.map { TranslationEngine.translate(lineBases($0), offset: Int($0[3]) ?? 0) }
    }

    /// The protein of the row named `name` in the database a GFF3 import builds from `url`, as Extract gives it and as
    /// the translation track gives it.
    func importedProteins(_ name: String, from url: URL) async throws -> [String?] {
        let databaseURL = root.appendingPathComponent("import-\(UUID().uuidString).db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: url, outputURL: databaseURL)
        let row = try XCTUnwrap(try AnnotationDatabase(url: databaseURL).query(nameFilter: name).first { $0.name == name })
        let extracted = try SequenceExtractor.extract(
            request: .defaultAnnotationRequest(for: row.toAnnotation(), isCircular: true),
            sequenceProvider: ExtractTopologyAllRoutesTests.provider, chromosomeLength: 5000
        )
        let track = TranslationEngine.translateCDS(annotation: row.toAnnotation()) { start, end in
            ExtractTopologyAllRoutesTests.provider("topo", start, min(end, 5000))
        }
        return [extracted.proteinSequence, track?.protein]
    }

    // MARK: - The export

    /// cdsA, the plus CDS 4,901..5,100 of phase 1, writes 4,901..5,000 of phase 1 and then 1..100 of phase
    /// (1 - 100) mod 3 = 0. cdsB, the minus CDS 4,951..5,050 of phase 2, reads 1..50 first, so 1..50 keeps phase 2 and
    /// 4,951..5,000 takes (2 - 50) mod 3 = 0. Each line alone gives its part of the protein, since 99 coding bases after
    /// phase 1 and 100 bases from phase 0 are 33 codons each, and 48 and 50 bases are 16 codons each. At the base cdsA
    /// wrote 1..100 phase 1 and 4,901..5,000 phase 0, and cdsB 1..50 phase 0 and 4,951..5,000 phase 2.
    func testTheExportOfACDSAcrossTheOriginPhasesEachLineInReadingOrder() async throws {
        let bundle = try await build("probe.gff3", Self.acrossOriginProbe, circular: true)
        let lines = try exportedLines(of: try database(in: bundle))
        let plus = cdsLines(lines, holding: "ID=cdsA"), minus = cdsLines(lines, holding: "ID=cdsB")
        XCTAssertEqual(plus, [["4901", "5000", "+", "1"], ["1", "100", "+", "0"]], "plus CDS, lines")
        XCTAssertEqual(readerProtein(plus), Self.plusProtein, "plus CDS, the protein of the lines")
        XCTAssertEqual(linesAlone(plus), [String(Self.plusProtein.prefix(33)), String(Self.plusProtein.suffix(33))])
        XCTAssertEqual(minus, [["4951", "5000", "-", "0"], ["1", "50", "-", "2"]], "minus CDS, lines")
        XCTAssertEqual(readerProtein(minus), Self.minusProtein, "minus CDS, the protein of the lines")
        XCTAssertEqual(linesAlone(minus), [String(Self.minusProtein.suffix(16)), String(Self.minusProtein.prefix(16))])
    }

    /// cdsE writes 4,801..4,900 of phase 0 and then 101..200 of phase (0 - 100) mod 3 = 2. cdsF reads 101..200 first,
    /// phase 0, and then 4,801..4,900 of phase 2. Alone, 100 bases from phase 0 are 33 codons and 98 bases from phase 2
    /// are 32, and the codon across the intron, the 34th of 66, belongs to neither line. At the base cdsE wrote 101..200
    /// phase 0 and 4,801..4,900 phase 2, and cdsF 101..200 phase 2 and 4,801..4,900 phase 0.
    func testTheExportOfASplicedCDSWhoseIntronSpansTheOriginPhasesEachLineInReadingOrder() async throws {
        let bundle = try await build("spliced.gff3", Self.splicedCDSProbe, circular: true)
        let lines = try exportedLines(of: try database(in: bundle))
        let plus = cdsLines(lines, holding: "ID=cdsE"), minus = cdsLines(lines, holding: "ID=cdsF")
        XCTAssertEqual(plus, [["4801", "4900", "+", "0"], ["101", "200", "+", "2"]], "plus spliced CDS, lines")
        XCTAssertEqual(readerProtein(plus), Self.splicedPlusProtein, "plus spliced CDS, the protein of the lines")
        XCTAssertEqual(linesAlone(plus), [
            String(Self.splicedPlusProtein.prefix(33)), String(Self.splicedPlusProtein.suffix(32)),
        ])
        XCTAssertEqual(minus, [["4801", "4900", "-", "2"], ["101", "200", "-", "0"]], "minus spliced CDS, lines")
        XCTAssertEqual(readerProtein(minus), Self.splicedMinusProtein, "minus spliced CDS, the protein of the lines")
        XCTAssertEqual(linesAlone(minus), [
            String(Self.splicedMinusProtein.suffix(32)), String(Self.splicedMinusProtein.prefix(33)),
        ])
    }

    /// The same two CDS from a GenBank record, `join(4901..5000,1..100)` with `/codon_start=2` and
    /// `complement(join(4951..5000,1..50))` with `/codon_start=3`, through the GenBank import, give the lines and
    /// proteins of cdsA and cdsB. At the base they wrote the same wrong lines as cdsA and cdsB.
    func testTheExportOfAGenBankCDSAcrossTheOriginPhasesEachLineInReadingOrder() async throws {
        let text = Self.genBankAcrossOrigin()
        XCTAssertNotEqual(text, ExtractTopologyAllRoutesTests.genBankText(), "the record holds the two CDS")
        let url = root.appendingPathComponent("origin.gb"), bed = root.appendingPathComponent("origin.bed")
        try text.write(to: url, atomically: true, encoding: .utf8)
        _ = try await NativeBundleBuilder().convertGenBankToBED(from: url, to: bed)
        let databaseURL = root.appendingPathComponent("origin.db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: databaseURL)
        let lines = try exportedLines(of: try AnnotationDatabase(url: databaseURL))
        let plus = cdsLines(lines, holding: "gene=plusG"), minus = cdsLines(lines, holding: "gene=minusG")
        XCTAssertEqual(plus, [["4901", "5000", "+", "1"], ["1", "100", "+", "0"]], "plus GenBank CDS, lines")
        XCTAssertEqual(readerProtein(plus), Self.plusProtein, "plus GenBank CDS, the protein of the lines")
        XCTAssertEqual(minus, [["4951", "5000", "-", "0"], ["1", "50", "-", "2"]], "minus GenBank CDS, lines")
        XCTAssertEqual(readerProtein(minus), Self.minusProtein, "minus GenBank CDS, the protein of the lines")
    }

    // MARK: - Read back by LGE

    /// The GFF3 import merges the lines of one ID into one row, and a bundle merge builds the merged bundle that way
    /// from this export. The row's 5' phase is the 5' line's, which the lines' location text names: the coordinates alone
    /// put 1..100 first on plus and 4,951..5,000 first on minus. At the base the import took phase 0 from those lines,
    /// and Extract and the translation track read both CDS in the wrong frame.
    func testExportedLinesAcrossTheOriginImportWithThePhaseOfTheirFivePrimeLine() async throws {
        let url = root.appendingPathComponent("exported.gff3")
        try Self.exportedAcrossOrigin.write(to: url, atomically: true, encoding: .utf8)
        let plus = try await importedProteins("cdsA", from: url), minus = try await importedProteins("cdsB", from: url)
        XCTAssertEqual(plus, [Self.plusProtein, Self.plusProtein], "plus CDS, Extract and the translation track")
        XCTAssertEqual(minus, [Self.minusProtein, Self.minusProtein], "minus CDS, Extract and the translation track")
    }

    /// The probe's bundle exported and imported again, as a bundle merge does, keeps both CDS in their frame. This held at
    /// the base too, since the export and the import put the 5' phase on the same wrong line, and it fails when only one
    /// of them reads the location text.
    func testAnExportedCDSAcrossTheOriginImportsAgainInItsFrame() async throws {
        let bundle = try await build("probe.gff3", Self.acrossOriginProbe, circular: true)
        let url = root.appendingPathComponent("round-trip.gff3")
        try AnnotationDatabaseGFFExporter.export(database: try database(in: bundle), to: url)
        let plus = try await importedProteins("cdsA", from: url), minus = try await importedProteins("cdsB", from: url)
        XCTAssertEqual(plus, [Self.plusProtein, Self.plusProtein], "plus CDS, Extract and the translation track")
        XCTAssertEqual(minus, [Self.minusProtein, Self.minusProtein], "minus CDS, Extract and the translation track")
    }

    /// The protein of the CDS row whose pairs hold `gene=<gene>` in the database a GFF3 import builds from `url`, as
    /// `importedProteins(_:from:)` reads a row by name. A GenBank-derived row is asked for by its gene pair.
    func importedProteins(gene: String, from url: URL) async throws -> [String?] {
        let databaseURL = root.appendingPathComponent("import-\(UUID().uuidString).db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: url, outputURL: databaseURL)
        let row = try XCTUnwrap(try AnnotationDatabase(url: databaseURL).query(limit: 100).first {
            $0.type == "CDS" && ($0.attributes ?? "").split(separator: ";").contains(Substring("gene=\(gene)"))
        })
        let extracted = try SequenceExtractor.extract(
            request: .defaultAnnotationRequest(for: row.toAnnotation(), isCircular: true),
            sequenceProvider: ExtractTopologyAllRoutesTests.provider, chromosomeLength: 5000
        )
        let track = TranslationEngine.translateCDS(annotation: row.toAnnotation()) { start, end in
            ExtractTopologyAllRoutesTests.provider("topo", start, min(end, 5000))
        }
        return [extracted.proteinSequence, track?.protein]
    }

    /// The GenBank-derived CDS of `testTheExportOfAGenBankCDSAcrossTheOriginPhasesEachLineInReadingOrder`, exported and
    /// imported again as a bundle merge does, keep their frame. The import takes the 5' phase from the 5' line's column 8.
    func testAnExportedGenBankCDSAcrossTheOriginImportsAgainInItsFrame() async throws {
        let url = root.appendingPathComponent("origin-merge.gb"), bed = root.appendingPathComponent("origin-merge.bed")
        try Self.genBankAcrossOrigin().write(to: url, atomically: true, encoding: .utf8)
        _ = try await NativeBundleBuilder().convertGenBankToBED(from: url, to: bed)
        let databaseURL = root.appendingPathComponent("origin-merge.db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: databaseURL)
        let exported = root.appendingPathComponent("genbank-round-trip.gff3")
        try AnnotationDatabaseGFFExporter.export(database: try AnnotationDatabase(url: databaseURL), to: exported)
        let plus = try await importedProteins(gene: "plusG", from: exported)
        let minus = try await importedProteins(gene: "minusG", from: exported)
        XCTAssertEqual(plus, [Self.plusProtein, Self.plusProtein], "plus GenBank CDS, Extract and the translation track")
        XCTAssertEqual(minus, [Self.minusProtein, Self.minusProtein], "minus GenBank CDS, Extract and the translation track")
    }
}
