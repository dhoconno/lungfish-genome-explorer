// RNASeqCountOfOneTests.swift - A count of 1 in an RNA-seq refusal reads in the singular (RNASEQ-IMPORT-COUNT-OF-ONE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishTestSupport
@testable import LungfishWorkflow

/// Lane P3 of the 2026-11-28 sweep listed the messages of the RNA-seq files that wrote a count of 1 in the plural.
/// Each case here puts a count of 1 in front of one of them.
final class RNASeqCountOfOneTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-count-of-one") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private func write(_ name: String, _ text: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// The words of the refusal that `body` ends in.
    private func refusal(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) -> String {
        do {
            try body()
            XCTFail("the input was accepted", file: file, line: line)
            return ""
        } catch let error as STARCountTableError {
            return error.message
        } catch let error as STARIndexError {
            return error.message
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
            return ""
        }
    }

    /// `STARCountTableReader.swift:70`, a ReadsPerGene.out.tab line of one cell.
    func testAReadsPerGeneLineOfOneColumnIsNamedInTheSingular() throws {
        let totals = "N_unmapped\t0\t0\t0\nN_multimapping\t0\t0\t0\nN_noFeature\t0\t0\t0\nN_ambiguous\t0\t0\t0\n"
        let url = try write("ReadsPerGene.out.tab", totals + "ND1\n")
        let words = refusal { _ = try STARCountTableReader.readGeneCounts(url, label: "star/ReadsPerGene.out.tab of the sample S1") }
        XCTAssertTrue(words.contains("line 5 holds 1 column, not 4"), words)
    }

    /// `STARCountTableReader.swift:112`, a featureCounts row of one cell under a header of seven.
    func testAFeatureCountsRowOfOneColumnIsNamedInTheSingular() throws {
        let program = "# Program:featureCounts v2.1.1; Command:\"featureCounts\"\n"
        let header = "Geneid\tChr\tStart\tEnd\tStrand\tLength\tA.bam\n"
        let table = try write("counts.txt", program + header + "ND1\n")
        let summary = try write("counts.txt.summary", "Status\tA.bam\nAssigned\t4\nUnassigned_NoFeatures\t0\n")
        let words = refusal {
            _ = try STARCountTableReader.readFeatureCounts(table: table, summary: summary, label: "t", summaryLabel: "s")
        }
        XCTAssertTrue(words.contains("line 3 holds 1 column, not 7"), words)
    }

    /// `TenxGTFFilter.swift:141`, a GTF of one host gene that the rule drops.
    func testAGTFOfOneGeneThatTheRuleDropsIsNamedInTheSingular() {
        let unnamed = "chrM\tUCSC\tgene\t1\t30\t.\t+\t.\tgene_id \"G1\";\n"
            + "chrM\tLGE\texon\t1\t30\t.\t+\t.\tgene_id \"G1\"; transcript_id \"G1:1\";\n"
        let words = refusal { _ = try TenxGTFFilter.filter(Data(unnamed.utf8), list: .mkgtf300, extraRecords: [], exonsAdded: []) }
        XCTAssertTrue(words.hasPrefix("The 10x filter rule mkgtf-3.0.0 drops the 1 gene of derived/genes.gtf, since "), words)
    }
}
