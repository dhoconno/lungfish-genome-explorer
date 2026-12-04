// ViralReconSamplesheetPlainFASTQNoSplitTests.swift - A plain FASTQ row the run sends as written is refused early
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 3, lanes W3D-8 and W3D-8F, row VIRALRECON-PLAIN-FASTQ-NO-SPLIT-LATE-REFUSAL (S3). The early row
// check refused a file that is not gzip only when another row needed a split. With no split the row went to viralrecon,
// which refused it after launch with the run bundle already written.

import LungfishIO
@testable import LungfishWorkflow
import XCTest

final class ViralReconSamplesheetPlainFASTQNoSplitTests: XCTestCase {
    private let r1 = URL(fileURLWithPath: "/reads/S1_R1.fastq")
    private let r2 = URL(fileURLWithPath: "/reads/S1_R2.fastq")

    private func pairedSample(_ files: [URL]) -> ViralReconSample {
        ViralReconSample(
            sampleName: "S1", sourceBundleURL: files[0], fastqURLs: files, barcode: nil, sequencingSummaryURL: nil
        )
    }

    private func pairedDecision(_ files: [URL]) -> ViralReconReadPairingDecision {
        ViralReconReadPairingDecision(
            sampleName: "S1", sourceFASTQURLs: files, layout: .pairedFiles, handling: .asPairs, reason: "test"
        )
    }

    // One paired row of plain .fastq files and no split anywhere: the row goes to viralrecon as written, so it is
    // refused here, before the run bundle, in the words the samplesheet writer uses.
    func testOnePairedPlainFASTQRowWithNoSplitIsRefused() throws {
        XCTAssertThrowsError(try ViralReconSamplesheetBuilder.refuseRowsViralReconRefuses(
            in: [pairedSample([r1, r2])], decisions: [pairedDecision([r1, r2])]
        )) { error in
            XCTAssertEqual(error as? ViralReconSamplesheetBuilder.ValidationError, .unsupportedIlluminaFASTQ(r1))
            XCTAssertEqual(
                error.localizedDescription,
                "The read file “S1_R1.fastq” does not end in .fastq.gz or .fq.gz, "
                    + "which viralrecon's samplesheet requires. Compress a plain FASTQ file with gzip, "
                    + "or rename a gzip file to end in .fastq.gz, and run again."
            )
        }
    }

    // The same row in gzip passes, so the check refuses only what viralrecon refuses.
    func testOnePairedGzipRowWithNoSplitPasses() throws {
        let gz = [URL(fileURLWithPath: "/reads/S1_R1.fastq.gz"), URL(fileURLWithPath: "/reads/S1_R2.fq.gz")]
        XCTAssertNoThrow(try ViralReconSamplesheetBuilder.refuseRowsViralReconRefuses(
            in: [pairedSample(gz)], decisions: [pairedDecision(gz)]
        ))
    }
}
