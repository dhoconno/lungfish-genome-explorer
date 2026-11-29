// GenBankWriterINSDCKeyTests.swift - GenBankWriter prints the INSDC key of an annotation's type
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Row KL-177 GENBANK-KEY-CASE (S2). A feature that GenBankReader did not read, such as one from a GFF3 file, a BED
// file or a captured selection, printed the type's raw value in lower case (`cds`, `mrna`). INSDC spells the keys
// `CDS`, `mRNA`, `tRNA`, `rRNA` and `ncRNA`, and the key must read back as the type.

import Foundation
import XCTest
import LungfishCore
@testable import LungfishIO

final class GenBankWriterINSDCKeyTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("genbank-insdc-key-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A GFF3 mRNA with its CDS, exported to GenBank, prints `mRNA` and `CDS`.
    func testAGFF3CDSAndMRNAExportAsCDSAndMRNA() async throws {
        let gff3 = folder.appendingPathComponent("genes.gff3")
        let text = "##gff-version 3\n"
            + "chr1\tsrc\tmRNA\t1\t90\t.\t+\t.\tID=m1;Name=m1\n"
            + "chr1\tsrc\tCDS\t10\t80\t.\t+\t0\tID=c1;Parent=m1\n"
        try text.write(to: gff3, atomically: true, encoding: .utf8)
        let annotations = try await GFF3Reader().readAsAnnotations(from: gff3)
        XCTAssertEqual(annotations.map(\.type).sorted { $0.rawValue < $1.rawValue }, [.cds, .mRNA])
        XCTAssertEqual(try exportedKeys(annotations).sorted(), ["CDS", "mRNA"])
    }

    /// The types that INSDC names print INSDC's spelling.
    func testEachTypeThatINSDCNamesPrintsINSDCsSpelling() {
        let expected: [(AnnotationType, String)] = [
            (.cds, "CDS"), (.mRNA, "mRNA"), (.gene, "gene"), (.exon, "exon"), (.intron, "intron"),
            (.rRNA, "rRNA"), (.tRNA, "tRNA"), (.ncRNA, "ncRNA"), (.misc_feature, "misc_feature"),
            (.utr5, "5'UTR"), (.utr3, "3'UTR"), (.repeatRegion, "repeat_region"), (.stem_loop, "stem_loop"),
            (.mobileElement, "mobile_element"), (.mat_peptide, "mat_peptide"), (.sig_peptide, "sig_peptide"),
            (.transit_peptide, "transit_peptide"), (.misc_binding, "misc_binding"),
            (.protein_bind, "protein_bind"), (.regulatory, "regulatory"), (.variation, "variation"),
            (.gap, "gap"), (.source, "source"), (.primer, "primer_bind"),
            // INSDC names no key ORF, SNP or polyA_signal, so they print the key of the map (GENBANK-NON-INSDC-KEYS).
            (.orf, "misc_feature"), (.snp, "variation"), (.polyASignal, "regulatory"),
        ]
        for (type, key) in expected {
            XCTAssertEqual(GenBankWriter.featureKey(of: Self.annotation(of: type)), key, "\(type)")
        }
    }

    /// Every key reads back as its type, alone or with the type note the key map adds (GENBANK-NON-INSDC-KEYS), which
    /// is the inverse of `GenBankReader.mapFeatureType`.
    func testEveryKeyReadsBackAsItsType() {
        for type in AnnotationType.allCases {
            let line = GenBankWriter.featureLine(of: Self.annotation(of: type))
            var qualifiers = line.qualifiers.filter { $0.key == "note" }.map { ["note": AnnotationQualifier($0.value)] }.first ?? [:]
            let stored = GenBankReader.storedType(ofKey: line.key, qualifiers: &qualifiers)
            XCTAssertEqual(GenBankReader.mapFeatureType(stored), type, "\(type) printed as \(line.key)")
        }
    }

    /// Row GENBANK-KEY-COLUMN-CUT. `restriction_site` has 16 characters and `contaminant_match` has 17, and the key
    /// column holds 15, so the column cut them to `restriction_sit` and `contaminant_mat`, and a re-read gave
    /// `misc_feature` with no word. INSDC names neither, so since GENBANK-NON-INSDC-KEYS each prints `misc_feature`
    /// with its type in a note, which reads back as the type.
    func testAKeyLongerThanTheKeyColumnPrintsWholeAndReadsBackAsItsType() throws {
        let types: [AnnotationType] = [.restrictionSite, .contaminantMatch]
        let annotations = types.enumerated().map { index, type in
            SequenceAnnotation(
                type: type, name: "a\(index)", chromosome: "chr1",
                start: index * 20, end: index * 20 + 10, strand: .forward
            )
        }
        let record = GenBankRecord(
            sequence: try Sequence(name: "chr1", alphabet: .dna, bases: String(repeating: "A", count: 100)),
            annotations: annotations,
            locus: LocusInfo(name: "chr1", length: 100, moleculeType: .dna, topology: .linear)
        )
        let url = folder.appendingPathComponent("long-key.gb")
        try GenBankWriter(url: url).write([record])

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\n     misc_feature    1..10\n                     /note=\"type: restriction_site\"\n"), text)
        XCTAssertTrue(text.contains("\n     misc_feature    21..30\n                     /note=\"type: contaminant_match\"\n"), text)
        let reread = try XCTUnwrap(GenBankReader(url: url).readAllSync().first)
        XCTAssertEqual(reread.annotations.map(\.type), types)
        XCTAssertEqual(reread.annotations.map { annotation in annotation.intervals.map { [$0.start, $0.end] } },
                       annotations.map { annotation in annotation.intervals.map { [$0.start, $0.end] } },
                       "a key longer than the column must not move the location")
    }

    // MARK: - Helpers

    private static func annotation(of type: AnnotationType) -> SequenceAnnotation {
        SequenceAnnotation(type: type, name: "a1", chromosome: "chr1", start: 0, end: 10, strand: .forward)
    }

    /// The keys of the feature lines GenBankWriter prints for `annotations`, in file order.
    private func exportedKeys(_ annotations: [SequenceAnnotation]) throws -> [String] {
        let record = GenBankRecord(
            sequence: try Sequence(name: "chr1", alphabet: .dna, bases: String(repeating: "A", count: 100)),
            annotations: annotations,
            locus: LocusInfo(name: "chr1", length: 100, moleculeType: .dna, topology: .linear)
        )
        let url = folder.appendingPathComponent("out.gb")
        try GenBankWriter(url: url).write([record])
        let text = try String(contentsOf: url, encoding: .utf8)
        // A feature line has five spaces and then its key. Qualifier and sequence lines have more spaces.
        return text.components(separatedBy: "\n")
            .filter { $0.hasPrefix("     ") && !$0.hasPrefix("      ") }
            .map { String($0.dropFirst(5).prefix(15)).trimmingCharacters(in: .whitespaces) }
    }
}
