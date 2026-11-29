// GenBankINSDCKeyMapTests.swift - GenBank export prints INSDC keys and keeps each stored type, GFF3 names renamed rows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W8-4 of backlog-zero 2026-11-29. Rows GENBANK-NON-INSDC-KEYS, GENBANK-SO-ONLY-TERM-NCRNA-CLASS,
// GENBANK-LONG-TYPE-LOSES-STORED-TYPE and STORED-TYPE-ODD-CHARACTERS-UNPINNED take one key map (BIO-c L2). The writer
// printed the raw value of a type INSDC does not name as the key (`transcript`, `SNP`, `promoter`, `lnc_RNA`, `my type`),
// and a stored type over 15 characters became `misc_feature` with nothing to say what it was. Each stored type now
// prints a key from INSDC's list, and a key that is not the stored type keeps it in one `/note="type: <stored type>"`,
// which `GenBankReader` reads back to the stored type. Row EXPORT-UNNAMED-EXON-GETS-TRACK-PREFIX (UX-b): when the GFF3
// export renames the ID of a row with no `Name`, it writes `Name=<the stored ID>`, so the reopened row keeps its name.

import Foundation
import LungfishCore
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class GenBankINSDCKeyMapTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "genbank-insdc-key-map")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// INSDC's feature keys (Feature Table Definition, Appendix II), as this lane lists them for BIO to check.
    static let insdcKeys: Set<String> = [
        "assembly_gap", "C_region", "CDS", "centromere", "D-loop", "D_segment", "exon", "gap", "gene", "iDNA", "intron",
        "J_segment", "mat_peptide", "misc_binding", "misc_difference", "misc_feature", "misc_recomb", "misc_RNA",
        "misc_structure", "mobile_element", "modified_base", "mRNA", "ncRNA", "N_region", "old_sequence", "operon", "oriT",
        "polyA_site", "precursor_RNA", "prim_transcript", "primer_bind", "propeptide", "protein_bind", "regulatory",
        "repeat_region", "rep_origin", "rRNA", "S_region", "sig_peptide", "source", "stem_loop", "STS", "telomere",
        "tmRNA", "transit_peptide", "tRNA", "unsure", "V_region", "V_segment", "variation", "3'UTR", "5'UTR",
    ]

    /// The six stored types of the ruling's red test, the key each prints and the class qualifier that key needs.
    static let storedTypes: [(stored: String, key: String, classQualifier: String?)] = [
        ("transcript", "misc_RNA", nil),
        ("lnc_RNA", "ncRNA", "/ncRNA_class=\"lncRNA\""),
        ("promoter", "regulatory", "/regulatory_class=\"promoter\""),
        ("SNP", "variation", nil),
        ("pseudogenic_transcript", "misc_feature", nil),
        ("my type", "misc_feature", nil),
    ]

    // MARK: - The key map

    /// A GFF3 of the six types goes into an annotation database and out to GenBank. Each feature line prints its key
    /// from INSDC's list in the key column, the key that is not its type keeps the type in one note, and the file reads
    /// back through `GenBankReader` to each stored type. A second write of the read file is the first file.
    func testAGFF3OfSixTypesExportsINSDCKeysAndReadsBackToEachStoredType() async throws {
        let gff3 = root.appendingPathComponent("six.gff3")
        var text = "##gff-version 3\n"
        for (index, entry) in Self.storedTypes.enumerated() {
            text += "chrT\tsrc\t\(entry.stored)\t\(index * 10 + 1)\t\(index * 10 + 5)\t.\t+\t.\tID=f\(index);Name=f\(index)\n"
        }
        try text.write(to: gff3, atomically: true, encoding: .utf8)
        let databaseURL = root.appendingPathComponent("six.db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: gff3, outputURL: databaseURL)
        let rows = try AnnotationDatabase(url: databaseURL)
            .queryByRegion(chromosome: "chrT", start: 0, end: 1000, limit: 100)
            .sorted { $0.start < $1.start }
        XCTAssertEqual(rows.map(\.type), Self.storedTypes.map(\.stored), "the import keeps each stored type")

        let written = try writeGenBank(rows.map { $0.toAnnotation(trackID: "genes") }, named: "six.gb")
        let blocks = Self.featureBlocks(written)
        XCTAssertEqual(blocks.map(\.key), Self.storedTypes.map(\.key), written)
        for (index, block) in blocks.enumerated() {
            let key = block.key
            XCTAssertTrue(Self.insdcKeys.contains(key), "\(key) is in INSDC's list")
            XCTAssertEqual(block.line, GenBankFeatureLineTests.line(key, "\(index * 10 + 1)..\(index * 10 + 5)"),
                           "the key keeps the key column")
        }
        for (block, entry) in zip(blocks, Self.storedTypes) {
            XCTAssertEqual(block.qualifiers.filter { $0.hasPrefix("/note=") }, ["/note=\"type: \(entry.stored)\""],
                           "\(entry.stored) keeps its type in one note")
            if let classQualifier = entry.classQualifier {
                XCTAssertTrue(block.qualifiers.contains(classQualifier), "\(entry.stored): \(block.qualifiers)")
            }
        }

        let url = root.appendingPathComponent("six.gb")
        let reread = try XCTUnwrap(GenBankReader(url: url).readAllSync().first)
        XCTAssertEqual(reread.annotations.map { $0.qualifier(GenBankReader.rawFeatureTypeQualifierKey) ?? "" },
                       Self.storedTypes.map(\.stored), "each feature reads back to its stored type")
        XCTAssertEqual(reread.annotations.map(\.type),
                       Self.storedTypes.map { AnnotationDatabaseRecord.annotationType(forStoredType: $0.stored).type })
        XCTAssertTrue(reread.annotations.allSatisfy { $0.qualifiers["note"] == nil && $0.note == nil },
                      "the type note is no note after the read")
        XCTAssertEqual(try writeGenBank(reread.annotations, named: "again.gb"), written, "a second write is the first file")
    }

    /// Every type the enum lists prints a key from INSDC's list, and a written file reads back to every type.
    func testEveryListedTypePrintsAnINSDCKeyAndReadsBackAsItsType() throws {
        let types = AnnotationType.allCases
        let annotations = types.enumerated().map { index, type in
            SequenceAnnotation(type: type, name: "a\(index)", chromosome: "chrT", start: index, end: index + 1, strand: .forward)
        }
        let written = try writeGenBank(annotations, named: "every-type.gb")
        let keys = Self.featureBlocks(written).map(\.key)
        XCTAssertEqual(keys.count, types.count, written)
        XCTAssertEqual(keys.filter { !Self.insdcKeys.contains($0) }, [], "every key is in INSDC's list")
        let reread = try XCTUnwrap(GenBankReader(url: root.appendingPathComponent("every-type.gb")).readAllSync().first)
        XCTAssertEqual(reread.annotations.map(\.type), types)
    }

    /// A pseudogene prints `gene` with `/pseudo`, and an SO ncRNA term outside INSDC's class list is `other`.
    func testAPseudogeneIsAGeneWithPseudoAndAnUnlistedRNATermIsClassOther() throws {
        let annotations = [
            SequenceAnnotation(type: .pseudogene, name: "p1", chromosome: "chrT", start: 0, end: 10, strand: .forward),
            AnnotationDatabaseRecord(
                rowID: 2, name: "s1", type: "scaRNA", chromosome: "chrT", start: 20, end: 30, strand: "+", attributes: "ID=s1"
            ).toAnnotation(),
        ]
        let blocks = Self.featureBlocks(try writeGenBank(annotations, named: "pseudo.gb"))
        XCTAssertEqual(blocks.map(\.key), ["gene", "ncRNA"])
        XCTAssertEqual(blocks.first?.qualifiers, ["/note=\"type: pseudogene\"", "/pseudo"])
        XCTAssertTrue(blocks.last?.qualifiers.contains("/ncRNA_class=\"other\"") == true, "\(blocks)")
        let reread = try XCTUnwrap(GenBankReader(url: root.appendingPathComponent("pseudo.gb")).readAllSync().first)
        XCTAssertEqual(reread.annotations.map { $0.qualifier(GenBankReader.rawFeatureTypeQualifierKey) ?? "" },
                       ["pseudogene", "scaRNA"])
    }

    /// SF1 of the BIO review. An SO name that ends in mRNA, tRNA or rRNA prints that key, a pseudogenic name is no
    /// `ncRNA`, and `pre_miRNA` is a value of INSDC's class list. Each reads back to its stored type.
    func testRNASubtypesPrintTheirOwnKeyAndPreMiRNAIsItsClass() throws {
        let stored = ["polyadenylated_mRNA", "mt_tRNA", "mt_rRNA", "pseudogenic_tRNA", "pre_miRNA"]
        let annotations = stored.enumerated().map { index, type in
            AnnotationDatabaseRecord(
                rowID: Int64(index + 1), name: "r\(index)", type: type, chromosome: "chrT",
                start: index * 10, end: index * 10 + 5, strand: "+", attributes: "ID=r\(index)"
            ).toAnnotation()
        }
        let blocks = Self.featureBlocks(try writeGenBank(annotations, named: "rna-subtypes.gb"))
        XCTAssertEqual(blocks.map(\.key), ["mRNA", "tRNA", "rRNA", "misc_feature", "ncRNA"])
        XCTAssertTrue(blocks.last?.qualifiers.contains("/ncRNA_class=\"pre_miRNA\"") == true, "\(blocks)")
        XCTAssertTrue(blocks.dropLast().allSatisfy { !$0.qualifiers.contains { $0.hasPrefix("/ncRNA_class=") } }, "\(blocks)")
        let reread = try XCTUnwrap(GenBankReader(url: root.appendingPathComponent("rna-subtypes.gb")).readAllSync().first)
        XCTAssertEqual(reread.annotations.map { $0.qualifier(GenBankReader.rawFeatureTypeQualifierKey) ?? "" }, stored)
    }

    /// A note that names the type of another key stays a note, so a file from elsewhere keeps its words.
    func testATypeNoteThatDoesNotFitTheKeyStaysANote() throws {
        let url = root.appendingPathComponent("foreign.gb")
        try GenBankFeatureLineTests.record([
            GenBankFeatureLineTests.line("gene", "1..10"), GenBankFeatureLineTests.qualifier("note=\"type: promoter\""),
        ]).write(to: url, atomically: true, encoding: .utf8)
        let annotation = try XCTUnwrap(GenBankReader(url: url).readAllSync().first?.annotations.first)
        XCTAssertEqual(annotation.type, .gene)
        XCTAssertEqual(annotation.qualifiers["note"]?.values, ["type: promoter"])
    }

    // MARK: - Odd characters (STORED-TYPE-ODD-CHARACTERS-UNPINNED)

    /// A stored type with a tab, or a blank one, writes `misc_feature` with no raw type attribute in GFF3 and a valid
    /// key with no note in GenBank. A type with a space keeps it in GFF3 column 3, and GenBank keeps it in the note.
    func testAStoredTypeWithATabOrBlankWritesNoRawTypeAndAValidKey() async throws {
        let stored = ["a\tb", " ", "my type"]
        let annotations = stored.enumerated().map { index, type in
            AnnotationDatabaseRecord(
                rowID: Int64(index + 1), name: "f\(index)", type: type, chromosome: "chrT",
                start: index * 10, end: index * 10 + 5, strand: "+", attributes: "ID=id\(index);Name=f\(index)"
            ).toAnnotation()
        }
        let gff3URL = root.appendingPathComponent("odd.gff3")
        try await GFF3Writer.write(annotations, to: gff3URL)
        let columns = try String(contentsOf: gff3URL, encoding: .utf8).split(separator: "\n")
            .filter { !$0.hasPrefix("#") }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        XCTAssertEqual(columns.map { $0[2] }, ["misc_feature", "misc_feature", "my type"])
        XCTAssertTrue(columns.allSatisfy { !($0.last ?? "").contains(GenBankReader.rawFeatureTypeQualifierKey) },
                      "\(columns)")

        let blocks = Self.featureBlocks(try writeGenBank(annotations, named: "odd.gb"))
        XCTAssertEqual(blocks.map(\.key), ["misc_feature", "misc_feature", "misc_feature"])
        XCTAssertEqual(blocks.map { $0.qualifiers.filter { $0.hasPrefix("/note=") } },
                       [[], [], ["/note=\"type: my type\""]])
    }

    // MARK: - EXPORT-UNNAMED-EXON-GETS-TRACK-PREFIX

    /// Two tracks each hold an exon `exon1` with no `Name`. The export keeps the IDs unique, writes no Name on the row it
    /// did not rename, and both rows reopen named `exon1`.
    func testTwoTracksWithAnUnnamedExon1ReopenWithBothRowsNamedExon1() async throws {
        let annotations = ["two-parent-b", "two-parent-c"].enumerated().map { index, track in
            AnnotationDatabaseRecord(
                rowID: Int64(index + 1), name: "exon1", type: "exon", chromosome: "chrT",
                start: 10, end: 50, strand: "+", attributes: "ID=exon1"
            ).toAnnotation(trackID: track)
        }
        let written = root.appendingPathComponent("two-tracks.gff3")
        try await GFF3Writer.write(annotations, to: written)
        let text = try String(contentsOf: written, encoding: .utf8)
        let attributes = text.split(separator: "\n").filter { !$0.hasPrefix("#") }
            .map { String($0.split(separator: "\t", omittingEmptySubsequences: false).last ?? "") }
        XCTAssertEqual(attributes.count, 2, text)
        XCTAssertEqual(attributes.first, "ID=exon1", "the row the export did not rename writes no Name")
        XCTAssertEqual(Set(attributes.compactMap { Self.value(of: "ID", in: $0) }).count, 2, "the IDs stay unique")

        let databaseURL = root.appendingPathComponent("two-tracks.db")
        _ = try await AnnotationDatabase.createFromGFF3(gffURL: written, outputURL: databaseURL)
        let reopened = try AnnotationDatabase(url: databaseURL).queryByRegion(chromosome: "chrT", start: 0, end: 1000, limit: 10)
        XCTAssertEqual(reopened.map(\.name), ["exon1", "exon1"], text)
    }

    // MARK: - Helpers

    /// Writes one 100-base record `chrT` holding `annotations` and returns the file's text.
    private func writeGenBank(_ annotations: [SequenceAnnotation], named name: String) throws -> String {
        let record = GenBankRecord(
            sequence: try Sequence(name: "chrT", alphabet: .dna, bases: String(repeating: "A", count: 100)),
            annotations: annotations,
            locus: LocusInfo(name: "chrT", length: 100, moleculeType: .dna, topology: .linear)
        )
        let url = root.appendingPathComponent(name)
        try GenBankWriter(url: url).write([record])
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Each feature of a GenBank text: its feature line, the key in its key column and its qualifier lines, trimmed.
    static func featureBlocks(_ text: String) -> [(line: String, key: String, qualifiers: [String])] {
        var blocks: [(line: String, key: String, qualifiers: [String])] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix(String(repeating: " ", count: 21)), !blocks.isEmpty {
                blocks[blocks.count - 1].qualifiers.append(line.trimmingCharacters(in: .whitespaces))
            } else if line.hasPrefix("     "), !line.hasPrefix("      ") {
                blocks.append((line, String(line.dropFirst(5).prefix(15)).trimmingCharacters(in: .whitespaces), []))
            }
        }
        return blocks
    }

    /// The value of attribute `key` in a GFF3 column 9.
    private static func value(of key: String, in column: String) -> String? {
        column.split(separator: ";").first { $0.hasPrefix("\(key)=") }.map { String($0.dropFirst(key.count + 1)) }
    }
}
