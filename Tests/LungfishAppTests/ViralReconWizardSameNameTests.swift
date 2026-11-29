// ViralReconWizardSameNameTests.swift - The Viral Recon wizard shows the same-name refusal when inputs are picked (W1-8)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
import XCTest
@testable import LungfishApp

final class ViralReconWizardSameNameTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-wizard-same-name-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Two Illumina bundles that both go by the sample name `NTC`, one from each of two runs.
    private func twoBundlesOfOneSampleName() throws -> [URL] {
        try ["Run A", "Run B"].map { run -> URL in
            let folder = root.appendingPathComponent(run, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let bundle = try InterleavedFASTQFixture.writeBundle(named: "NTC", in: folder, pairCount: 2, naming: .casava)
            var metadata = try XCTUnwrap(FASTQMetadataStore.load(for: bundle.fastqURL))
            metadata.sequencingPlatform = .illumina
            FASTQMetadataStore.save(metadata, for: bundle.fastqURL)
            return bundle.bundleURL
        }
    }

    // VIRALRECON-SAME-NAME-WIZARD-LATE (S3). The sheet detects the platform from the picked inputs first. Detection
    // refuses two inputs of one sample name, and the sheet's `try?` reads that refusal as "no platform detected". It
    // then resolves the inputs once more with the platform picker's default, `.illumina`, which resolved each input
    // alone and never checked the set, so the words came only at Run. The resolve the sheet makes when the inputs are
    // picked refuses the set.
    func testTwoInputsOfOneSampleNameAreRefusedWhenTheInputsArePicked() throws {
        let urls = try twoBundlesOfOneSampleName()

        // The two lines of the sheet's `refreshResolvedInputs` that choose the platform to resolve with.
        let detected = try? ViralReconWizardInputPolicy.resolveInputs(urls, platformOverride: nil)
        let platformOverride: ViralReconPlatform? = detected == nil ? .illumina : nil

        XCTAssertThrowsError(
            try ViralReconWizardInputPolicy.resolveInputs(urls, platformOverride: platformOverride),
            "the same-name refusal shows when the inputs are picked, not after Run"
        ) { error in
            XCTAssertTrue(error is ViralReconSamplesheetBuilder.SharedSampleNameError, "\(error)")
        }
    }
}
