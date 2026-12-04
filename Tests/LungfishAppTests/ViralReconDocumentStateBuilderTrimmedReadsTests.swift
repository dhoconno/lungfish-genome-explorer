// ViralReconDocumentStateBuilderTrimmedReadsTests.swift - What the Run Quality Summary row says its trimmed column counts
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 3, lane W3D-8, row VIRALRECON-TRIMMED-READS-COLUMN-WORDS (S3). viralrecon fills
// "# Trimmed reads (iVar)" from the flagstat total of the iVar-trimmed BAM, the reads left after primer trimming, and
// the row's words did not say so.

import XCTest
@testable import LungfishApp

final class ViralReconDocumentStateBuilderTrimmedReadsTests: XCTestCase {
    func testTheRunQualitySummaryRowSaysWhatTrimmedReadsCounts() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vr-w3d8-trimmed-\(UUID().uuidString)", isDirectory: true)
        let reports = root.appendingPathComponent("reports", isDirectory: true)
        try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Data("x".utf8).write(to: reports.appendingPathComponent("summary_variants_metrics_mqc.csv"))

        let state = try XCTUnwrap(ViralReconDocumentStateBuilder.state(forBundleAt: root, sampleName: "S1"))

        let row = try XCTUnwrap(state.sections.flatMap { $0.rows }.first { $0.label == "Run Quality Summary" })
        XCTAssertTrue(row.detail.contains("\"# Trimmed reads (iVar)\""), row.detail)
        XCTAssertTrue(row.detail.contains("left after iVar removed primers"), row.detail)
        XCTAssertTrue(
            row.detail.hasSuffix(
                " \"# Trimmed reads (iVar)\" counts the reads left after iVar removed primers, from the flagstat of the "
                    + "iVar-trimmed BAM, so it shows the same number as \"# Mapped reads\" when that column read the same file."
            ),
            row.detail
        )
    }
}
