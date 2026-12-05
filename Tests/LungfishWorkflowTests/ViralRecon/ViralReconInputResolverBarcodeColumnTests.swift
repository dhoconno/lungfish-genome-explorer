// ViralReconInputResolverBarcodeColumnTests.swift - A barcode column of a header-and-row metadata.csv is read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 3, lane W3D-8, row VIRALRECON-METADATA-BARCODE-COLUMN-IGNORED (S3). The header-and-row form of
// metadata.csv keys each row by its first column, so asking it for the key "barcode" never found a `barcode` column.
// The bundles took index barcodes, and two bundles that declared one barcode were not refused.

import LungfishIO
@testable import LungfishWorkflow
import XCTest

final class ViralReconInputResolverBarcodeColumnTests: XCTestCase {
    private var temp: URL!

    override func setUpWithError() throws {
        temp = try ViralReconWorkflowTestFixtures.makeTempDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temp)
    }

    private func nanoporeBundle(named name: String, metadataCSV: String) throws -> URL {
        try ViralReconWorkflowTestFixtures.writeFastqBundle(
            named: name,
            in: temp,
            fastqText: "@read1\nACGT\n+\n!!!!\n",
            metadataCSV: metadataCSV,
            sidecarJSON: #"{"sequencingPlatform":"oxfordNanopore"}"#
        )
    }

    func testABarcodeColumnOfTheHeaderAndRowFormIsRead() throws {
        let bundle = try nanoporeBundle(named: "Patient", metadataCSV: "sample,barcode\nS1,barcode07")

        let resolved = try ViralReconInputResolver.resolveInputs(from: [bundle])

        XCTAssertEqual(resolved.first?.barcode, "barcode07")
    }

    // The column names are matched without regard to letter case, and `barcode` comes before `barcode_id`.
    func testTheBarcodeColumnIsFoundInAnyLetterCaseAndBeforeBarcodeID() throws {
        let bundle = try nanoporeBundle(named: "Patient", metadataCSV: "Sample,Barcode_ID,BARCODE\nS1,BC03,barcode05")

        let resolved = try ViralReconInputResolver.resolveInputs(from: [bundle])

        XCTAssertEqual(resolved.first?.barcode, "barcode05")
    }

    // Two bundles that declare one barcode in that column would share one barcode folder, so they are refused.
    func testTwoBundlesWhoseBarcodeColumnsGiveOneBarcodeAreRefused() throws {
        let first = try nanoporeBundle(named: "PatientA", metadataCSV: "sample,barcode\nS1,barcode07")
        let second = try nanoporeBundle(named: "PatientB", metadataCSV: "sample,barcode\nS2,barcode07")

        XCTAssertThrowsError(try ViralReconInputResolver.resolveInputs(from: [first, second])) { error in
            let shared = error as? ViralReconSamplesheetBuilder.SharedBarcodeError
            XCTAssertEqual(shared?.barcode, "07", "\(error)")
        }
    }

    // Rows that give two barcodes leave the sample's barcode unknown, so the bundle is refused in words.
    func testDataRowsThatGiveTwoBarcodesAreRefusedInWords() throws {
        let bundle = try nanoporeBundle(named: "Pooled", metadataCSV: "sample,barcode\nS1,barcode07\nS1,barcode08")

        XCTAssertThrowsError(try ViralReconInputResolver.resolveInputs(from: [bundle])) { error in
            XCTAssertEqual(
                error.localizedDescription,
                "metadata.csv in Pooled.lungfishfastq gives more than one barcode (barcode07, barcode08). "
                    + "Keep one row, then run again."
            )
        }
    }

    // An Illumina run names no barcode folder, so its bundle's barcode rows are neither read nor refused.
    func testAnIlluminaBundleWhoseRowsGiveTwoBarcodesIsNotRefused() throws {
        let bundle = try ViralReconWorkflowTestFixtures.writeFastqBundle(
            named: "Pooled",
            in: temp,
            fastqText: "@read1\nACGT\n+\n!!!!\n",
            metadataCSV: "sample,barcode\nS1,barcode07\nS1,barcode08",
            sidecarJSON: #"{"sequencingPlatform":"illumina"}"#
        )

        XCTAssertNoThrow(try ViralReconInputResolver.resolveInputs(from: [bundle]))
    }

    // The key-value form was read before the fix and is read the same way.
    func testTheKeyValueFormIsUnchanged() throws {
        let bundle = try nanoporeBundle(named: "Patient", metadataCSV: "key,value\nsample_name,S1\nbarcode,barcode09")

        let resolved = try ViralReconInputResolver.resolveInputs(from: [bundle])

        XCTAssertEqual(resolved.first?.barcode, "barcode09")
    }
}
