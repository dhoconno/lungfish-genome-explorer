// GenBankCodonStartPartOrderConformanceTests.swift - /codon_start sits on the part first in reading order, both routes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCore
@testable import LungfishWorkflow
import LungfishIO
import LungfishTestSupport

/// GENBANK-CODON-START-PART-ORDER (backlog-zero W3A-3 row 4, a probe). `join(complement(20..30),complement(1..10))` and
/// `join(1..10,complement(20..30))`, each with `/codon_start=2`, translate from the second base of the part first in
/// reading order, after a plain read and after a download bundle reloads the CDS from its annotation database. The
/// builder runs the managed bgzip and samtools faidx, so the class skips without them unless `LUNGFISH_REQUIRE_TOOLS=1`.
final class GenBankCodonStartPartOrderConformanceTests: XCTestCase {
    func testCodonStartTwoReadsFromThePartFirstInReadingOrderOnBothRoutes() async throws {
        let client = RecordedNCBIEFetchClient(genBank: Self.record, gff3: .missing)
        let builder = GenBankDownloadBundleBuilder(
            ncbiService: NCBIService(apiKey: nil, httpClient: client, environment: [:]))
        do {
            try await builder.validateTools()
        } catch {
            try ToolAvailability.skipOrFail("Managed bgzip and samtools are required: \(error)")
        }
        let root = try TestTempDirectory.make(prefix: "genbank-codon-start")
        defer { TestTempDirectory.cleanup(root) }
        let file = root.appendingPathComponent("plain.gb")
        try Self.record.write(to: file, atomically: true, encoding: .utf8)
        let plain = try XCTUnwrap(GenBankReader(url: file).readAllSync().first).annotations.filter { $0.type == .cds }

        let bundle = try await builder.downloadAndBuild(
            accession: "ZZ000003.1", outputDirectory: root, includeGFF3Annotations: false)
        let database = try AnnotationDatabase(
            url: bundle.appendingPathComponent("annotations/ncbi_genbank_annotations.db"), readWrite: false)
        let reloaded = database.query(types: ["CDS"], limit: 10).map { $0.toAnnotation() }

        // The coding bases in reading order: a reads complement(20..30) then complement(1..10), b reads 1..10 then
        // complement(20..30). codon_start=2 skips the first of them.
        let expected = [
            "a": Self.protein(Self.reverseComplement(Self.bases(20, 30)) + Self.reverseComplement(Self.bases(1, 10))),
            "b": Self.protein(Self.bases(1, 10) + Self.reverseComplement(Self.bases(20, 30))),
        ]
        for (route, annotations) in [("plain read", plain), ("download bundle", reloaded)] {
            XCTAssertEqual(annotations.map(\.name).sorted(), ["a", "b"], route)
            for annotation in annotations {
                let result = TranslationEngine.translateCDS(annotation: annotation, sequenceProvider: { start, end in
                    String(Self.sequence.dropFirst(start).prefix(end - start))
                })
                let want = try XCTUnwrap(expected[annotation.name])
                XCTAssertEqual(result.map { String($0.protein.prefix(5)) }, String(want.prefix(5)), "\(route) \(annotation.name)")
            }
        }
    }

    static let sequence = "ATGGCGTACGATCGTAGCTAGCTACGATCGATCGTAGCTA"

    /// The bases of the 1-based span `start...end`.
    static func bases(_ start: Int, _ end: Int) -> String {
        String(sequence.dropFirst(start - 1).prefix(end - start + 1))
    }

    static func reverseComplement(_ bases: String) -> String {
        String(bases.reversed().map { ["A": "T", "T": "A", "C": "G", "G": "C"][$0] ?? "N" })
    }

    /// The protein of `coding` from its second base, the frame codon_start=2 names.
    static func protein(_ coding: String) -> String {
        let frame = Array(coding.dropFirst())
        return String(stride(from: 0, to: frame.count - 2, by: 3).map {
            CodonTable.standard.translate(String(frame[$0..<$0 + 3]))
        })
    }

    static let record = """
        LOCUS       ZZ000003                  40 bp    DNA     linear   VRL 01-JAN-2024
        DEFINITION  Lungfish stand-in record with two CDS whose first part in reading order is not the lowest.
        ACCESSION   ZZ000003
        VERSION     ZZ000003.1
        FEATURES             Location/Qualifiers
             CDS             join(complement(20..30),complement(1..10))
                             /gene="a"
                             /codon_start=2
             CDS             join(1..10,complement(20..30))
                             /gene="b"
                             /codon_start=2
        ORIGIN
                1 atggcgtacg atcgtagcta gctacgatcg atcgtagcta
        //

        """
}
