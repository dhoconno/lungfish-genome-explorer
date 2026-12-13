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
        }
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
    }
}
