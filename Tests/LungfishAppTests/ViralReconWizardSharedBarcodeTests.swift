// ViralReconWizardSharedBarcodeTests.swift - The Viral Recon wizard shows the shared-barcode refusal when inputs are picked (X4-3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishWorkflow
import XCTest
@testable import LungfishApp

final class ViralReconWizardSharedBarcodeTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-wizard-shared-barcode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Two Nanopore bundles, `S1` and `S2`, whose metadata both give the barcode `barcode01`. The resolver reads a
    /// barcode with `FASTQBundleCSVMetadata.value(forKey:)`, which takes a `key,value` file, so a header and a row of
    /// columns would give no barcode, and the two bundles would take the index barcodes `01` and `02`.
    private func twoBundlesOnOneBarcode() throws -> [URL] {
        try ["S1", "S2"].map { name -> URL in
            let bundle = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            let fastq = bundle.appendingPathComponent("\(name).fastq")
            try "@read1\nACGTACGTAC\n+\nIIIIIIIIII\n".write(to: fastq, atomically: true, encoding: .utf8)
            try "key,value\nbarcode,barcode01\n"
                .write(to: bundle.appendingPathComponent("metadata.csv"), atomically: true, encoding: .utf8)
            try #"{"sequencingPlatform":"oxfordNanopore"}"#
                .write(to: fastq.appendingPathExtension("lungfish-meta.json"), atomically: true, encoding: .utf8)
            return bundle
        }
    }

    // VIRALRECON-SHARED-BARCODE-WIZARD-LATE (S3). The sheet detects the platform from the picked inputs first, and a
    // refusal there reads as "no platform detected", so it resolves the inputs once more with the platform picker's
    // default, `.illumina`. That branch resolved each input alone and never checked the set, so two Nanopore inputs on
    // one barcode were refused only by `stageNanoporeInputs` at Run. The resolve the sheet makes when the inputs are
    // picked refuses the set. The sheet then shows the error's own words, because its `describeInputError` returns
    // `localizedDescription` for any error that is not a `ResolveError`.
    func testTwoNanoporeInputsOnOneBarcodeAreRefusedWhenTheInputsArePicked() throws {
        let urls = try twoBundlesOnOneBarcode()

        // The two lines of the sheet's `refreshResolvedInputs` that choose the platform to resolve with.
        let detected = try? ViralReconWizardInputPolicy.resolveInputs(urls, platformOverride: nil)
        let platformOverride: ViralReconPlatform? = detected == nil ? .illumina : nil

        XCTAssertThrowsError(
            try ViralReconWizardInputPolicy.resolveInputs(urls, platformOverride: platformOverride),
            "the shared-barcode refusal shows when the inputs are picked, not after Run"
        ) { error in
            XCTAssertTrue(error is ViralReconSamplesheetBuilder.SharedBarcodeError, "\(error)")
        }
    }
}
