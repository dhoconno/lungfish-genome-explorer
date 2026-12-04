// MetadataSubcommandRecordNamesEditsJournalTests.swift - The CLI metadata import's record names the edits journal
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero lane W3A-17, METADATA-CLI-RECORD-MISSES-EDITS-FILE (S3). `lungfish import metadata` writes
// `metadata/sample_metadata_edits.json` beside the sheet (`SampleMetadataStore.persist`), but its record named only
// `metadata/sample_metadata.tsv`. The app's import names both, with the `editJournalDestination` default
// (`SampleMetadataBundleImportService`). No tool runs, so no number changes.

import XCTest
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishWorkflow

final class MetadataSubcommandRecordNamesEditsJournalTests: XCTestCase {
    private var projectRoot: URL!
    private var bundleURL: URL!

    override func setUpWithError() throws {
        projectRoot = try TestTempDirectory.make(prefix: "metadata-cli-edits-journal")
        bundleURL = projectRoot.appendingPathComponent("Run.lungfish12s", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
        let manifest = TwelveSAmpliconResultBundleManifest(
            outputName: "Run",
            analysisName: "Run",
            referencePath: "reference.fa",
            targetTablePath: "targets.tsv",
            countMatrixPath: "sample-target-counts.tsv",
            sampleTablePath: "samples.tsv",
            readFatePath: "read-fate.json",
            provenancePath: ProvenanceWriter.provenanceFilename
        )
        try TwelveSAmpliconResultBundle.writeManifest(manifest, to: bundleURL)
        try """
        sample\tsample_name\tinput_reads\texact_match_reads\tunresolved_reads\tambiguous_exact_reads\tchimera_candidate_reads\texact_match_percent\tunresolved_percent
        SampleA\tSample A\t10\t8\t2\t0\t0\t80.0\t20.0
        """.write(to: bundleURL.appendingPathComponent("samples.tsv"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(projectRoot)
    }

    /// The record of `lungfish import metadata` names the journal the same import writes, as the app's record does.
    func testTheCLIImportRecordNamesTheEditsJournalItWrites() throws {
        let sheetURL = projectRoot.appendingPathComponent("twelve-s-metadata.csv")
        try "sample,site,cohort\nSampleA,Hilo,batch-1\n".write(to: sheetURL, atomically: true, encoding: .utf8)

        try MetadataSubcommand.parse([sheetURL.path, "--bundle", bundleURL.path, "--quiet"]).run()

        let journalURL = bundleURL.appendingPathComponent("metadata/sample_metadata_edits.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalURL.path), "the import writes the journal")
        let record = try ProvenanceJSON.decoder.decode(
            ProvenanceEnvelope.self,
            from: Data(contentsOf: bundleURL.appendingPathComponent(ProvenanceWriter.provenanceFilename))
        )
        let journal = record.outputs.first { $0.path.hasSuffix("metadata/sample_metadata_edits.json") }
        XCTAssertNotNil(journal, "outputs: \(record.outputs.map(\.path))")
        XCTAssertEqual(journal?.role, .output)
        XCTAssertEqual(journal?.format, .json)
        XCTAssertTrue(record.outputs.contains { $0.path.hasSuffix("metadata/sample_metadata.tsv") })
        XCTAssertEqual(
            record.options.defaults["editJournalDestination"],
            .string("metadata/sample_metadata_edits.json")
        )
    }
}
