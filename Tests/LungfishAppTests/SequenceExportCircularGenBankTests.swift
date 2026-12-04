// SequenceExportCircularGenBankTests.swift - The app's GenBank export keeps a circular record circular
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GENBANK-EXPORT-CIRCULAR-SITE-AS-JOIN (BIO S1, review W3A-3 B1). The app's export staging wrote every GenBank record
// with a linear LOCUS, so a circular record's site `20^1` came out as the two-base `join(20,1)`. The open document
// holds the sequences `GenBankReader` returns, as `DocumentLoader` and `DocumentManager.loadGenBank` append
// `record.sequence` unchanged, so the test builds the export snapshot the same way.

import Foundation
import XCTest
@testable import LungfishApp
import LungfishCore
import LungfishIO
import LungfishTestSupport

final class SequenceExportCircularGenBankTests: XCTestCase {
    func testTheExportStagingKeepsACircularRecordsTopologyAndItsOriginSite() throws {
        let text = try exported("""
            LOCUS       circA                     20 bp    DNA     circular SYN 01-JAN-2026
            DEFINITION  Synthetic circular record for the feature line rule.
            FEATURES             Location/Qualifiers
                 misc_feature    16..5
                 misc_feature    20^1
            ORIGIN
                    1 acgtacgtac ggttaaccgg
            //

            """)
        let lines = text.components(separatedBy: "\n")
        XCTAssertTrue(lines.first?.contains(" circular") ?? false, lines.first ?? text)
        XCTAssertTrue(lines.contains("     misc_feature    16..5"), text)
        XCTAssertTrue(lines.contains("     misc_feature    20^1"), text)
        XCTAssertFalse(text.contains("join(20,1)"), text)
    }

    /// A linear record keeps its linear LOCUS and its site.
    func testTheExportStagingKeepsALinearRecordLinear() throws {
        let text = try exported("""
            LOCUS       lineA                     20 bp    DNA     linear   SYN 01-JAN-2026
            DEFINITION  Synthetic linear record.
            FEATURES             Location/Qualifiers
                 misc_feature    9^10
            ORIGIN
                    1 acgtacgtac ggttaaccgg
            //

            """)
        XCTAssertTrue(text.components(separatedBy: "\n").first?.contains(" linear") ?? false, text)
        XCTAssertTrue(text.contains("     misc_feature    9^10"), text)
    }

    /// Copy as FASTA of an open circular GenBank file reads `isCircular` from the open sequence
    /// (`ViewerViewController+Extraction.swift:97`), so a feature across the origin gives the bases across it, not the
    /// whole box. A linear record stays linear.
    func testCopyAsFASTAOfAnOpenCircularGenBankFileReadsAcrossTheOrigin() throws {
        let circular = try opened("""
            LOCUS       circA                     20 bp    DNA     circular SYN 01-JAN-2026
            DEFINITION  Synthetic circular record for the feature line rule.
            FEATURES             Location/Qualifiers
                 misc_feature    16..5
                 misc_feature    20^1
            ORIGIN
                    1 acgtacgtac ggttaaccgg
            //

            """)
        XCTAssertEqual(circular[0].sequence.isCircular, true)
        let feature = try XCTUnwrap(circular[0].annotations.first { $0.type == .misc_feature })
        let sequence = circular[0].sequence
        let result = try SequenceExtractor.extract(
            request: .defaultAnnotationRequest(for: feature, isCircular: sequence.isCircular),
            sequenceProvider: { _, start, end in sequence[start..<end] },
            chromosomeLength: 20
        )
        XCTAssertEqual(result.nucleotideSequence, "ACCGGACGTA", "bases 16..20 then 1..5")
        XCTAssertTrue(result.fastaHeader.contains("across the origin"), result.fastaHeader)

        let linear = try opened("""
            LOCUS       lineA                     20 bp    DNA     linear   SYN 01-JAN-2026
            DEFINITION  Synthetic linear record.
            FEATURES             Location/Qualifiers
                 misc_feature    9^10
            ORIGIN
                    1 acgtacgtac ggttaaccgg
            //

            """)
        XCTAssertEqual(linear[0].sequence.isCircular, false)
    }

    /// The records `GenBankReader` returns for `record`, as the app opens a GenBank file.
    private func opened(_ record: String) throws -> [GenBankRecord] {
        let root = try TestTempDirectory.make(prefix: "copy-circular-genbank")
        defer { TestTempDirectory.cleanup(root) }
        let url = root.appendingPathComponent("in.gb")
        try record.write(to: url, atomically: true, encoding: .utf8)
        return try GenBankReader(url: url).readAllSync()
    }

    /// The text the export staging writes for `record` opened as the app opens a GenBank file.
    private func exported(_ record: String) throws -> String {
        let root = try TestTempDirectory.make(prefix: "export-circular-genbank")
        defer { TestTempDirectory.cleanup(root) }
        let url = root.appendingPathComponent("in.gb")
        try record.write(to: url, atomically: true, encoding: .utf8)
        let records = try GenBankReader(url: url).readAllSync()
        let snapshot = SequenceExportDocumentSnapshot(
            name: "in", url: url, sequences: records.map(\.sequence), annotations: records.flatMap(\.annotations))
        let formatter = GenBankWriter(url: URL(fileURLWithPath: "/dev/null"))
        return SequenceExportStaging.genBankRecords(snapshot, date: "01-JAN-2026").map(formatter.format).joined()
    }
}
