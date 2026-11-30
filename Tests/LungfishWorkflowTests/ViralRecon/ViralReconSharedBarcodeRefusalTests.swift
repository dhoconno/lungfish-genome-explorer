// ViralReconSharedBarcodeRefusalTests.swift - Two Nanopore inputs on one barcode are refused when the samples are made (X4-3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishWorkflow

final class ViralReconSharedBarcodeRefusalTests: XCTestCase {
    private func nanoporeInput(_ name: String, barcode: String?) -> ViralReconResolvedInput {
        ViralReconResolvedInput(
            bundleURL: URL(fileURLWithPath: "/runs/\(name).lungfishfastq"),
            sampleName: name,
            fastqURLs: [URL(fileURLWithPath: "/runs/\(name).lungfishfastq/\(name).fastq")],
            platform: .nanopore,
            barcode: barcode,
            sequencingSummaryURL: nil
        )
    }

    // VIRALRECON-SHARED-BARCODE-WIZARD-LATE (S3). `makeSamples` is where the wizard, the app's Run and `workflow run`
    // with bundle inputs make their samples, and it refused two inputs of one name but not two inputs on one barcode.
    // That came only from `stageNanoporeInputs` at Run. "barcode01" and "BC1" are one barcode folder once normalized.
    func testMakeSamplesRefusesTwoNanoporeInputsOnOneBarcode() {
        let inputs = [nanoporeInput("S1", barcode: "barcode01"), nanoporeInput("S2", barcode: "BC1")]

        XCTAssertThrowsError(try ViralReconInputResolver.makeSamples(from: inputs)) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "The inputs “S1.lungfishfastq” and “S2.lungfishfastq” both use the barcode “01”, "
                    + "and viralrecon reads each barcode folder as one sample, "
                    + "so the reads of one would replace the reads of the other. "
                    + "Give one of them its own barcode in its metadata, and run again."
            )
        }
    }

    // An input with no barcode takes its place in the list, and a typed barcode can meet that fallback.
    func testMakeSamplesRefusesATypedBarcodeThatMeetsTheIndexFallback() {
        let inputs = [nanoporeInput("S1", barcode: "02"), nanoporeInput("S2", barcode: nil)]

        XCTAssertThrowsError(try ViralReconInputResolver.makeSamples(from: inputs)) { error in
            XCTAssertTrue(error is ViralReconSamplesheetBuilder.SharedBarcodeError, "\(error)")
        }
    }

    // Two inputs on two barcodes stay two samples.
    func testMakeSamplesKeepsTwoNanoporeInputsOnTwoBarcodes() throws {
        let samples = try ViralReconInputResolver.makeSamples(
            from: [nanoporeInput("S1", barcode: "01"), nanoporeInput("S2", barcode: nil)]
        )

        XCTAssertEqual(samples.map(\.barcode), ["01", "02"])
    }
}
