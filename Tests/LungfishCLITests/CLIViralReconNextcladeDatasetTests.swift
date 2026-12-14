// CLIViralReconNextcladeDatasetTests.swift - What a Viral Recon run's record says about its Nextclade dataset
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Bundle panel lane L2 (BIO faults ruling, item 6). The record names the dataset name and tag the run asked for, and,
// when the run's output holds the dataset's own `pathogen.json`, the tag Nextclade reports. An Illumina run publishes no
// dataset folder (`conf/modules_illumina.config` has no NEXTCLADE_DATASETGET entry), so its record names the request
// alone and never guesses a reported tag. The class name holds `ViralReconNextcladeDatasetTests` so that the X2 filter
// runs it beside the request and words tests.

import Foundation
import XCTest
@testable import LungfishCLI
@testable import LungfishWorkflow

final class CLIViralReconNextcladeDatasetTests: XCTestCase {
    private static let name = "sars-cov-2"
    private static let tag = "2024-10-17--16-48-48Z"

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-nextclade-record-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func options(
        params: [String: String]
    ) throws -> (explicit: [String: ParameterValue], resolved: [String: ParameterValue]) {
        let workflow = try XCTUnwrap(NFCoreSupportedWorkflowCatalog.workflow(named: "nf-core/viralrecon"))
        let request = NFCoreRunRequest(
            workflow: workflow, version: "3.0.0", executor: .docker, inputURLs: [],
            outputDirectory: root.appendingPathComponent("results", isDirectory: true), params: params
        )
        let command = try RunSubcommand.parse(["nf-core/viralrecon", "--input", "/tmp/s.csv", "--executor", "docker"])
        let result = command.viralReconRunOptions(request: request, prepareOnly: false, releaseVersion: "3.0.0")
        return (result.explicit, result.resolvedDefaults)
    }

    private func writeDatasetFile(tag: String) throws {
        let folder = root.appendingPathComponent("results/genome/\(Self.name)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pathogen: [String: Any] = [
            "schemaVersion": "3.0.0",
            "version": ["updatedAt": "2024-10-17T16:48:48Z", "tag": tag, "compatibility": ["cli": "3.0.0-alpha.0"]],
        ]
        try JSONSerialization.data(withJSONObject: pathogen).write(to: folder.appendingPathComponent("pathogen.json"))
    }

    /// The name and tag a request asked for are among the options the caller chose, as the wizard's request passes them.
    func testTheRecordNamesTheDatasetThatWasAskedFor() throws {
        let result = try options(params: ["nextclade_dataset_name": Self.name, "nextclade_dataset_tag": Self.tag])
        XCTAssertEqual(result.explicit["nextclade_dataset_name"], .string(Self.name))
        XCTAssertEqual(result.explicit["nextclade_dataset_tag"], .string(Self.tag))
        XCTAssertNil(result.resolved["nextclade_dataset_name"], "a value the caller passed is not a resolved default")
    }

    /// The dataset's own version file names the tag Nextclade reports, and the record keeps it beside the one asked for.
    func testTheRecordNamesTheTagTheDatasetFileReports() throws {
        try writeDatasetFile(tag: Self.tag)
        let result = try options(params: ["nextclade_dataset_name": Self.name, "nextclade_dataset_tag": Self.tag])
        XCTAssertEqual(result.resolved["nextclade_dataset_reported_tag"], .string(Self.tag))
    }

    func testAReportedTagThatDiffersFromTheOneAskedForIsRecordedAsItIs() throws {
        try writeDatasetFile(tag: "2026-10-28--15-04-26Z")
        let result = try options(params: ["nextclade_dataset_name": Self.name, "nextclade_dataset_tag": Self.tag])
        XCTAssertEqual(result.explicit["nextclade_dataset_tag"], .string(Self.tag))
        XCTAssertEqual(result.resolved["nextclade_dataset_reported_tag"], .string("2026-10-28--15-04-26Z"))
    }

    /// Absent beats a guess. A run that published no dataset folder, or one whose file names no tag, records no
    /// reported tag.
    func testARunWhoseOutputHoldsNoDatasetFileRecordsNoReportedTag() throws {
        XCTAssertNil(try options(params: ["nextclade_dataset_name": Self.name]).resolved["nextclade_dataset_reported_tag"])
        let folder = root.appendingPathComponent("results/genome/\(Self.name)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"schemaVersion\": \"3.0.0\"}".utf8).write(to: folder.appendingPathComponent("pathogen.json"))
        XCTAssertNil(try options(params: ["nextclade_dataset_name": Self.name]).resolved["nextclade_dataset_reported_tag"])
    }
}
