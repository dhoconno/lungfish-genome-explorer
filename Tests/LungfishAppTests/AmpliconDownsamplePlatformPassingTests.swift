// AmpliconDownsamplePlatformPassingTests.swift - The app passes the platform it holds to amplicon-downsample
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishIO
import LungfishTestSupport
import LungfishWorkflow
@testable import LungfishApp

/// R-PLAT-1 Q2: the app always passes the platform it holds (the bundle's record, its own reading of the headers, the
/// Platform picker), so the command never guesses again where the app knows.
@MainActor
final class AmpliconDownsamplePlatformPassingTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "amplicon-platform-app")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A bundle of one read whose headers name no platform, with a metadata record naming `platform` when given.
    private func bundle(named name: String, recording platform: SequencingPlatform?) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let reads = bundle.appendingPathComponent("reads.fastq")
        try Data("@r1\nACGT\n+\nIIII\n".utf8).write(to: reads)
        if let platform {
            try FASTQMetadataStore.write(PersistedFASTQMetadata(sequencingPlatform: platform), for: reads)
        }
        return bundle
    }

    private func state(for bundle: URL) -> FASTQOperationDialogState {
        FASTQOperationDialogState(
            initialCategory: .searchSubsetting, selectedInputURLs: [bundle], availableToolIDs: [.ampliconDownsample]
        )
    }

    private static func flag(_ name: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }

    func testTheToolPassesThePlatformTheBundleRecords() throws {
        let cases: [(String, SequencingPlatform, AmpliconPlatformChoice)] = [
            ("Illumina", .illumina, .illumina), ("Nanopore", .oxfordNanopore, .ont),
        ]
        for (name, recorded, choice) in cases {
            let parent = try bundle(named: name, recording: recorded)
            let state = state(for: parent)
            XCTAssertEqual(state.ampliconDownsampleDetectedPlatform, choice, name)
            let request = try XCTUnwrap(state.ampliconDownsampleRequest, name)
            XCTAssertEqual(request.platform, choice, "\(name): the platform the app holds reaches the command")
            let arguments = request.cliArguments(inputPath: parent.path, outputTarget: "<derived>")
            XCTAssertEqual(Self.flag("--platform", in: arguments), choice.rawValue, name)
            XCTAssertEqual(request.platformOrigin, .bundleMetadata, name)
            XCTAssertEqual(Self.flag("--platform-origin", in: arguments), "bundle-metadata", name)
        }
    }

    func testAPlatformTheBundleDoesNotRecordIsTheAppsOwnReading() throws {
        let parent = try bundle(named: "Casava", recording: nil)
        let reads = parent.appendingPathComponent("reads.fastq")
        var text = ""
        for index in 1...8 {
            text += "@A00123:8:H7KJ2DSXY:1:1101:\(10_000 + index):1000 1:N:0:ACGT\n"
                + String(repeating: "ACGT", count: 37) + "AC\n+\n" + String(repeating: "F", count: 150) + "\n"
        }
        try text.write(to: reads, atomically: true, encoding: .utf8)
        let state = state(for: parent)
        let detected = try XCTUnwrap(state.ampliconDownsampleDetectedPlatform, "the app reads CASAVA names as Illumina")
        XCTAssertNil(state.ampliconDownsampleRecordedPlatform)
        XCTAssertEqual(state.ampliconDownsampleRequest?.platform, detected)
        XCTAssertEqual(state.ampliconDownsampleRequest?.platformOrigin, .appDetection)
    }

    func testThePickersPlatformReachesTheCommandWhenTheAppHoldsNone() throws {
        let parent = try bundle(named: "Unknown", recording: nil)
        let state = state(for: parent)
        XCTAssertNil(state.ampliconDownsampleDetectedPlatform, "the reads name no platform, so the picker shows")
        XCTAssertNil(state.ampliconDownsampleRequest?.platform, "with no pick the command reads the reads")
        state.ampliconDownsampleSettings.platform = .illumina
        let arguments = try XCTUnwrap(state.ampliconDownsampleRequest)
            .cliArguments(inputPath: parent.path, outputTarget: "<derived>")
        XCTAssertEqual(Self.flag("--platform", in: arguments), "illumina")
        XCTAssertEqual(Self.flag("--platform-origin", in: arguments), "tool-picker")
    }

    // MARK: - The import follow-up

    private func importConfiguration(chosen: Bool) -> FASTQImportConfiguration {
        FASTQImportConfiguration(
            inputFiles: [URL(fileURLWithPath: "/in/S1_R1.fastq.gz")], detectedPlatform: .illumina,
            confirmedPlatform: .illumina, platformIsUserChoice: chosen, pairingMode: .pairedEnd,
            qualityBinning: .fiveStep, skipClumpify: true, deleteOriginals: false, postImportRecipe: nil,
            resolvedPlaceholders: [:], recipeName: nil, compressionLevel: nil
        ).settingAmpliconDownsample(1000)
            .settingAmpliconDownsamplePrimer(AmpliconDownsamplePrimerInput(scheme: "ARTIC-SARS-CoV-2-V5.3.2", referencePath: "/r/ref.fasta"))
    }

    private func followUpArguments(_ configuration: FASTQImportConfiguration) throws -> [String] {
        let bundle = URL(fileURLWithPath: "/p/Project.lungfish/Imports/S1.lungfishfastq", isDirectory: true)
        let request = try XCTUnwrap(FASTQImportAmpliconDownsample.launchRequest(for: bundle, configuration: configuration))
        return try FASTQOperationCLIInvocationBuilder().buildInvocation(
            for: request, outputTargetPath: "<derived>", pairingMode: nil
        ).arguments
    }

    func testTheImportFollowUpNamesTheSRARecordOrTheSheetAsTheOrigin() throws {
        let archive = try followUpArguments(importConfiguration(chosen: false).namingArchivePlatform(.illumina))
        XCTAssertEqual(Self.flag("--platform", in: archive), "illumina")
        XCTAssertEqual(Self.flag("--platform-origin", in: archive), "sra-metadata")

        let sheet = try followUpArguments(importConfiguration(chosen: true))
        XCTAssertEqual(Self.flag("--platform", in: sheet), "illumina")
        XCTAssertEqual(Self.flag("--platform-origin", in: sheet), "import-sheet")

        let failedLookup = try followUpArguments(importConfiguration(chosen: false))
        XCTAssertNil(Self.flag("--platform", in: failedLookup), "with no record and no choice the command reads the reads")
        XCTAssertNil(Self.flag("--platform-origin", in: failedLookup))
    }
}
