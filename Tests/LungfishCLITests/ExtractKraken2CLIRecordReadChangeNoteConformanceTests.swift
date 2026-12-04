// ExtractKraken2CLIRecordReadChangeNoteConformanceTests.swift - The command's record of a Kraken 2 extraction from
// changed read files keeps the read-change note
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishCore
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishCLI

/// EXTRACT-KRAKEN2-CLI-RECORD-NO-READ-CHANGE-NOTE (W3C-2 row 3). The read file a Kraken 2 result was made from has
/// another size now, but every read the result names is there with the length kraken2 saw, so Extract goes on and says
/// that the files changed (BIO-READ-IDENTITY 4.2, 4.3). The app's bundle record keeps that note. The record that
/// `lungfish-cli extract reads --by-classifier --tool kraken2` writes kept none. The extraction runs the managed seqkit,
/// so this is a Conformance class. `ExtractReadsScanNoteRecordTests` is the stand-in for the recording step.
@MainActor
final class ExtractKraken2CLIRecordReadChangeNoteConformanceTests: XCTestCase {
    private static let sentence = "changed after this result was made"
    private var root: URL!
    private var bundle: URL!
    private var resultFolder: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "extract-kraken2-cli-read-change-note")
        let project = root.appendingPathComponent("P.lungfish", isDirectory: true)
        _ = try ProjectFile.create(at: project, name: "P")
        bundle = project.appendingPathComponent("Imports/s.lungfishfastq", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        resultFolder = project.appendingPathComponent("Analyses/kraken2-s", isDirectory: true)
        try FileManager.default.createDirectory(at: resultFolder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// The result recorded a size one byte off the read file's own: every record the run writes holds the note among
    /// its resolved options, and none among the options the person gave.
    func testTheRecordOfAnExtractionFromChangedFilesHoldsTheNote() async throws {
        let folder = try await extract(recordedSizeOffset: 1)

        let records = try recordNames(in: folder)
        XCTAssertFalse(records.isEmpty, "the run writes a record")
        for name in records {
            let options = try envelope(at: folder.appendingPathComponent(name)).options
            let note = options.resolvedDefaults["bamScanNote"]?.stringValue ?? ""
            XCTAssertTrue(note.contains(Self.sentence), "\(name) holds the note: \(options.resolvedDefaults)")
            XCTAssertTrue(note.contains("Imports/s.lungfishfastq"), "\(name) names the reads' place: \(note)")
            XCTAssertNil(options.explicit["bamScanNote"], "\(name): the person gave no note")
        }
    }

    /// The result recorded the read file's own size: no record holds a note.
    func testAnExtractionFromUnchangedFilesRecordsNoNote() async throws {
        let folder = try await extract(recordedSizeOffset: 0)

        let records = try recordNames(in: folder)
        XCTAssertFalse(records.isEmpty, "the run writes a record")
        for name in records {
            let options = try envelope(at: folder.appendingPathComponent(name)).options
            XCTAssertNil(options.resolvedDefaults["bamScanNote"], name)
            XCTAssertNil(options.explicit["bamScanNote"], name)
        }
    }

    // MARK: - Helpers

    /// Writes reads r1 to r4 of 20 bases and a result that classifies them to taxon 562 and recorded the read file's
    /// size `offset` bytes off its own, runs `extract reads --by-classifier --tool kraken2 --taxon 562`, and returns the
    /// folder the FASTQ went to.
    private func extract(recordedSizeOffset offset: UInt64) async throws -> URL {
        guard await NativeToolRunner.shared.isToolAvailable(.seqkit) else {
            try ToolAvailability.skipOrFail("managed seqkit is not installed")
        }
        let payload = bundle.appendingPathComponent("reads.fastq")
        let names = ["r1", "r2", "r3", "r4"]
        try zip(names, ["A", "C", "G", "T"]).map { name, base in
            "@\(name)\n\(String(repeating: base, count: 20))\n+\n\(String(repeating: "I", count: 20))\n"
        }.joined().write(to: payload, atomically: true, encoding: .utf8)
        let report = resultFolder.appendingPathComponent("classification.kreport")
        try "100.00\t4\t0\tR\t1\troot\n100.00\t4\t4\tS\t562\t  Escherichia coli\n"
            .write(to: report, atomically: true, encoding: .utf8)
        let krakenOutput = resultFolder.appendingPathComponent("classification.kraken")
        try names.map { "C\t\($0)\t562\t20\t562:16\n" }.joined().write(to: krakenOutput, atomically: true, encoding: .utf8)
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: payload.path)[.size] as? UInt64)
        var config = ClassificationConfig(
            inputFiles: [payload], isPairedEnd: false, databaseName: "TestDB",
            databasePath: URL(fileURLWithPath: "/nonexistent/db", isDirectory: true), outputDirectory: resultFolder
        )
        config.originalInputFiles = [bundle]
        config.readFileIdentities = [ReadFileIdentity(url: payload, sizeBytes: size + offset, sha256: nil)]
        try ClassificationResult(
            config: config, tree: try KreportParser.parse(url: report), reportURL: report, outputURL: krakenOutput,
            brackenURL: nil, runtime: 1, toolVersion: "2.1.3", provenanceId: nil
        ).save(to: resultFolder)

        let output = root.appendingPathComponent("out/taxon.fastq").standardizedFileURL
        let argv = [
            "--by-classifier", "--tool", "kraken2", "--result", resultFolder.path, "--taxon", "562", "-o", output.path,
        ]
        var command = try ExtractReadsSubcommand.parse(argv)
        command.testingRawArgs = argv
        try command.validate()
        try await command.run()
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path), "the reads are written")
        return output.deletingLastPathComponent()
    }

    private func recordNames(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix("provenance.json") }.sorted()
    }

    private func envelope(at url: URL) throws -> ProvenanceEnvelope {
        try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: Data(contentsOf: url))
    }
}
