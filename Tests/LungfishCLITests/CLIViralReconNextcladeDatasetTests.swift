// CLIViralReconNextcladeDatasetTests.swift - What a Viral Recon run's record says about its Nextclade dataset
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Bundle panel lane L2 (BIO faults ruling, item 6) and the F-TAG fix after G2's real run. The record names the dataset
// name and tag the run asked for, and, when the run's output holds the dataset's own `pathogen.json`, the tag Nextclade
// reports. A Nanopore run with `--save_reference` publishes that folder under `genome/`. An Illumina run has no
// NEXTCLADE_DATASETGET entry in `conf/modules_illumina.config`, so nf-core's default publish rule puts the folder under
// `nextclade/<name>/`. G2's real run published `nextclade/sars-cov-2/pathogen.json` with `version.tag`
// 2024-10-17--16-48-48Z. A run whose output holds no such file records the request alone and never guesses a reported
// tag. The class name holds `ViralReconNextcladeDatasetTests` so that the X2 filter runs it beside the request and
// words tests.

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

    /// What NEXTCLADE_RUN publishes in a real Illumina run (G2 Phase B) is its `*.csv` tables, under the consensus
    /// folder's own `nextclade/`, with no dataset file beside them.
    private func writeIlluminaTables() throws {
        let tables = root.appendingPathComponent("results/variants/ivar/consensus/bcftools/nextclade", isDirectory: true)
        try FileManager.default.createDirectory(at: tables, withIntermediateDirectories: true)
        try Data("seqName,clade\nsample.B,22E\n".utf8).write(to: tables.appendingPathComponent("sample.B.csv"))
    }

    /// The dataset NEXTCLADE_DATASETGET fetched, as a real Illumina run publishes it at `nextclade/<name>/`. G2 Phase B
    /// found `pathogen.json`, `reference.fasta`, `sequences.fasta` and more beside it. A nil `tag` leaves `version.tag` out.
    private func writeIlluminaDataset(tag: String?) throws {
        let folder = root.appendingPathComponent("results/nextclade/\(Self.name)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var version: [String: Any] = [
            "updatedAt": "2024-10-17T16:48:48Z", "compatibility": ["cli": "3.0.0-alpha.0", "web": "3.0.0-alpha.0"],
        ]
        version["tag"] = tag
        let pathogen: [String: Any] = ["schemaVersion": "3.0.0", "version": version]
        try JSONSerialization.data(withJSONObject: pathogen).write(to: folder.appendingPathComponent("pathogen.json"))
        try Data(">MN908947.3\nACGT\n".utf8).write(to: folder.appendingPathComponent("reference.fasta"))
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

    /// F-TAG. G2's real Illumina run published `nextclade/sars-cov-2/pathogen.json` with the pinned `version.tag`, and its
    /// record left the tag Nextclade reports out, because the reader walked only `genome/`.
    func testAnIlluminaRunRecordsTheTagItsPublishedDatasetFileReports() throws {
        try writeIlluminaTables()
        try writeIlluminaDataset(tag: Self.tag)
        let result = try options(params: ["nextclade_dataset_name": Self.name, "nextclade_dataset_tag": Self.tag])
        XCTAssertEqual(result.resolved["nextclade_dataset_reported_tag"], .string(Self.tag))
        XCTAssertEqual(result.explicit["nextclade_dataset_tag"], .string(Self.tag), "the tag asked for stays beside it")
    }

    func testAnIlluminaReportedTagThatDiffersFromTheOneAskedForIsRecordedAsItIs() throws {
        try writeIlluminaTables()
        try writeIlluminaDataset(tag: "2026-10-28--15-04-26Z")
        let result = try options(params: ["nextclade_dataset_name": Self.name, "nextclade_dataset_tag": Self.tag])
        XCTAssertEqual(result.explicit["nextclade_dataset_tag"], .string(Self.tag))
        XCTAssertEqual(result.resolved["nextclade_dataset_reported_tag"], .string("2026-10-28--15-04-26Z"))
    }

    /// Absent beats a guess on the Illumina route too. The tables NEXTCLADE_RUN publishes name no dataset tag, and a
    /// dataset file that names none gives none.
    func testAnIlluminaRunWhoseOutputHoldsNoDatasetTagRecordsNoReportedTag() throws {
        try writeIlluminaTables()
        XCTAssertNil(try options(params: ["nextclade_dataset_name": Self.name]).resolved["nextclade_dataset_reported_tag"])
        try writeIlluminaDataset(tag: nil)
        XCTAssertNil(try options(params: ["nextclade_dataset_name": Self.name]).resolved["nextclade_dataset_reported_tag"])
    }

    /// A Nanopore run's record is as it was. Its `genome/` folder is read first, so the tag it reports stands even when a
    /// `nextclade/` folder with another tag sits beside it.
    func testAGenomeFolderIsReadBeforeTheNextcladeFolder() throws {
        try writeDatasetFile(tag: "2026-10-28--15-04-26Z")
        try writeIlluminaDataset(tag: Self.tag)
        let result = try options(params: ["nextclade_dataset_name": Self.name, "nextclade_dataset_tag": Self.tag])
        XCTAssertEqual(result.resolved["nextclade_dataset_reported_tag"], .string("2026-10-28--15-04-26Z"))
    }
}
