// ViralReconSharedSampleNameWordsTests.swift - The same-name refusal claims only what was measured (W1-8)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishWorkflow

final class ViralReconSharedSampleNameWordsTests: XCTestCase {
    private func refusal(name: String, otherName: String) -> ViralReconSamplesheetBuilder.SharedSampleNameError {
        ViralReconSamplesheetBuilder.SharedSampleNameError(
            name: name,
            input: URL(fileURLWithPath: "/runs/Run A/NTC.lungfishfastq"),
            otherName: otherName,
            otherInput: URL(fileURLWithPath: "/runs/Run B/NTC.lungfishfastq"),
            platform: .illumina
        )
    }

    // VIRALRECON-SAME-NAME-WORDS-OVERCLAIM (S3). That viralrecon joins the reads of one sample name into one sample
    // was measured for Illumina only (CAT_FASTQ joins same-sample rows). For Nanopore, two barcodes of one name run
    // as two tasks whose results share names, and what follows was not measured. The error carries no platform, so
    // the clause that says the reads are joined names Illumina.
    func testTheJoinedReadsClauseNamesIlluminaOnly() {
        XCTAssertEqual(
            refusal(name: "NTC", otherName: "NTC").errorDescription,
            "The inputs “Run A/NTC.lungfishfastq” and “Run B/NTC.lungfishfastq” both have the sample name “NTC”, "
                + "and an Illumina run of viralrecon would join their reads into one sample. "
                + "Rename the sample of one of them in its metadata, and run again."
        )
    }
}
