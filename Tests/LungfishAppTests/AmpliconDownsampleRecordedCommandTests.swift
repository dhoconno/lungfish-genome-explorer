// AmpliconDownsampleRecordedCommandTests.swift - The recorded Downsample per Amplicon command parses as the leaf
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishCLI
import LungfishIO
import LungfishWorkflow
@testable import LungfishApp

/// The command the Operations row records for Downsample per Amplicon goes through the shipped parser and comes back
/// as `lungfish-cli fastq amplicon-downsample` holding the request's values. A flag spelling that drifts from the
/// leaf fails here (review L3, rebase check 4).
final class AmpliconDownsampleRecordedCommandTests: XCTestCase {
    private let input = URL(fileURLWithPath: "/p/S1.lungfishfastq", isDirectory: true)
    private let folder = "/p/S1.lungfishfastq/derivatives"

    func testTheRecordedCommandParsesAsTheLeaf() throws {
        let defaults = try parsed(FASTQAmpliconDownsampleRequest())
        XCTAssertEqual(defaults.input, input.path)
        XCTAssertEqual(defaults.output, "\(folder)/amplicon-cap-n1000.lungfishfastq")
        XCTAssertEqual(defaults.cap, 1000)
        XCTAssertEqual(defaults.seed, 1)
        XCTAssertEqual(defaults.platform, "auto")
        XCTAssertEqual(defaults.floor, "quality")
        XCTAssertNil(defaults.primerBED)
        XCTAssertNil(defaults.reference)
        XCTAssertEqual(defaults.globalOptions.outputFormat, .json, "the runner reads the leaf's events")
        XCTAssertEqual(defaults.globalOptions.threads, 8)
        let defaultOptions = try defaults.options()
        XCTAssertNil(defaultOptions.platform, "auto reads the read headers")
        XCTAssertTrue(defaultOptions.qualityFloor)
        XCTAssertEqual(defaultOptions.unassigned, AmpliconDownsamplingDefaults.unassignedPolicy)

        var request = FASTQAmpliconDownsampleRequest(cap: 500, seed: 7, threads: 1)
        request.platform = .ont
        request.minimumMeanQuality = 12
        request.identity = 0.85
        request.clusterCoverage = 0.5
        request.readsToCluster = 20_000
        request.rescueRounds = 3
        request.unassigned = .drop
        request.primerBEDPath = "/s/primers.bed"
        request.referencePath = "/r/ref.fasta"
        let every = try parsed(request)
        XCTAssertEqual(every.output, "\(folder)/amplicon-cap-n500.lungfishfastq")
        XCTAssertEqual(every.primerBED, "/s/primers.bed")
        XCTAssertEqual(every.reference, "/r/ref.fasta")
        XCTAssertEqual(every.globalOptions.outputFormat, .json)
        let options = try every.options()
        XCTAssertEqual(options.cap, 500)
        XCTAssertEqual(options.seed, 7)
        XCTAssertEqual(options.threads, 1)
        XCTAssertEqual(options.platform, .ont)
        XCTAssertTrue(options.qualityFloor)
        XCTAssertEqual(options.minMeanQuality, 12)
        XCTAssertEqual(options.identity, 0.85)
        XCTAssertEqual(options.queryCoverage, 0.5)
        XCTAssertEqual(options.discoverySampleUnits, 20_000)
        XCTAssertEqual(options.rescueRounds, 3)
        XCTAssertEqual(options.unassigned.rawValue, "drop")

        request.dropLowQualityFirst = false
        XCTAssertFalse(try parsed(request).options().qualityFloor, "the box off is --floor none")
    }

    /// The row command the begin records (`beginFASTQLaunchRequestOperation`), parsed by the shipped parser.
    private func parsed(_ request: FASTQAmpliconDownsampleRequest) throws -> FastqAmpliconDownsampleSubcommand {
        let launch = FASTQOperationLaunchRequest.derivative(
            request: .ampliconDownsample(request), inputURLs: [input], outputMode: .perInput
        )
        let invocation = try FASTQOperationCLIInvocationBuilder().buildInvocation(
            for: launch, outputTargetPath: folder, pairingMode: nil
        )
        let command = FASTQOperationCLIInvocationBuilder.commandLine(for: invocation)
        return try RecordedCLICommand.parse(command, as: FastqAmpliconDownsampleSubcommand.self)
    }
}
