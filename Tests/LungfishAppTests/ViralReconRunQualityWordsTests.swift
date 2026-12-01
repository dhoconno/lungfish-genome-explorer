// ViralReconRunQualityWordsTests.swift - What the Run Quality Summary row says about its mapped-reads column
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X4-4, row VIRALRECON-MULTIQC-MAPPED-AND-N-QUALITY (md:47). viralrecon's MultiQC table is
// meant to read two flagstat files for its mapped-reads and trimmed-reads columns, and both carry one number. The row
// already says the figure is viralrecon's own (`ViralReconDocumentSectionTests`), and now says which files it reads.

import XCTest
@testable import LungfishApp

final class ViralReconRunQualityWordsTests: XCTestCase {
    private func makeBundle(reports: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vr-x44-words-\(UUID().uuidString)", isDirectory: true)
        let reportsDirectory = root.appendingPathComponent("reports", isDirectory: true)
        try FileManager.default.createDirectory(at: reportsDirectory, withIntermediateDirectories: true)
        for name in reports {
            try Data("x".utf8).write(to: reportsDirectory.appendingPathComponent(name))
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    // The column reads one of two flagstat files and the table does not say which, so the row's words name both.
    func testTheRunQualitySummaryRowSaysWhichFlagstatFilesMappedReadsReads() throws {
        let bundle = try makeBundle(reports: ["summary_variants_metrics_mqc.csv"])

        let state = try XCTUnwrap(ViralReconDocumentStateBuilder.state(forBundleAt: bundle, sampleName: "S1"))

        let row = try XCTUnwrap(state.sections.flatMap { $0.rows }.first { $0.label == "Run Quality Summary" })
        XCTAssertTrue(
            row.detail.contains("On an Illumina run it reads one of two flagstat files, the bowtie2 one or the iVar one, and the table does not say which, so it can differ from the reads bowtie2 mapped."),
            row.detail)
    }
}
