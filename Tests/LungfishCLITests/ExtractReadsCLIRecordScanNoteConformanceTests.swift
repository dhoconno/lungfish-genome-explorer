// ExtractReadsCLIRecordScanNoteConformanceTests.swift - The command's record of a TaxTriage extraction keeps the scan note
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishWorkflow
@testable import LungfishCLI

/// EXTRACT-CLI-RECORD-NO-SCAN-NOTE (X6-6B, review X6-6 R3). When a TaxTriage result's `minimap2/` folder holds no BAM
/// named for the sample, the extraction scans the folder and reads the one file it finds, and the app's record of
/// that extraction says so (`bamScanNote`). The record `lungfish-cli extract reads --by-classifier` writes kept no
/// such note. These runs need samtools, so they live in a Conformance class.
final class ExtractReadsCLIRecordScanNoteConformanceTests: XCTestCase {
    private static let sentence = "the one file in the minimap2 folder"

    /// A result whose `minimap2/` holds only `S1_2.bam`, so the extraction of S1 scans and takes that file. Every
    /// record the run writes holds the note among its resolved options and not among the options the person gave,
    /// and the record the run signed still verifies.
    func testTheRecordOfATaxTriageExtractionHoldsTheScanNote() async throws {
        _ = try await ToolAvailability.require("samtools", environment: "samtools")
        let key = ProvenanceSigningConfiguration.signingKeyEnvironmentKey
        let saved = ProcessInfo.processInfo.environment[key]
        setenv(key, "x6-6b-throwaway-signing-key", 1)
        defer { if let saved { setenv(key, saved, 1) } else { unsetenv(key) } }
        let root = try TestTempDirectory.make(prefix: "ExtractScanNote")
        defer { TestTempDirectory.cleanup(root) }
        let output = try await extract(root: root, bamName: "S1_2.bam")

        let folder = output.deletingLastPathComponent()
        let records = try recordNames(in: folder)
        XCTAssertEqual(records.count, 2, "the folder record and the FASTQ's sidecar: \(records)")
        for name in records {
            let options = try envelope(at: folder.appendingPathComponent(name)).options
            let note = options.resolvedDefaults["bamScanNote"]?.stringValue ?? ""
            XCTAssertTrue(note.contains(Self.sentence), "\(name) holds the scan note: \(options.resolvedDefaults)")
            XCTAssertNil(options.explicit["bamScanNote"], "\(name): the person gave no scan note")
        }
        let verify = try ProvenanceCommand.VerifySubcommand.parse([folder.path])
        try await verify.run()
    }

    /// A result whose `minimap2/` holds the sample's own `S1.bam` needs no scan, so no record holds a note.
    func testARunOnTheSamplesOwnBAMRecordsNoScanNote() async throws {
        _ = try await ToolAvailability.require("samtools", environment: "samtools")
        let root = try TestTempDirectory.make(prefix: "ExtractScanNoteOwn")
        defer { TestTempDirectory.cleanup(root) }
        let output = try await extract(root: root, bamName: "S1.bam")

        let folder = output.deletingLastPathComponent()
        let records = try recordNames(in: folder)
        XCTAssertEqual(records.count, 2, "the folder record and the FASTQ's sidecar: \(records)")
        for name in records {
            let options = try envelope(at: folder.appendingPathComponent(name)).options
            XCTAssertNil(options.resolvedDefaults["bamScanNote"], name)
            XCTAssertNil(options.explicit["bamScanNote"], name)
        }
    }

    // MARK: - Helpers

    /// Runs `extract reads --by-classifier --tool taxtriage` for sample S1 on a result whose `minimap2/` holds the
    /// fixture BAM under `bamName`, and returns the FASTQ it wrote.
    private func extract(root: URL, bamName: String) async throws -> URL {
        let result = root.appendingPathComponent("Run.lungfish/Analyses/taxtriage-run", isDirectory: true)
        let minimap2 = result.appendingPathComponent("minimap2", isDirectory: true)
        try FileManager.default.createDirectory(at: minimap2, withIntermediateDirectories: true)
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nvd/secondary-supplementary", isDirectory: true)
        for (source, name) in [("S1.filtered.bam", bamName), ("S1.filtered.bam.bai", bamName + ".bai")] {
            try FileManager.default.copyItem(
                at: fixture.appendingPathComponent(source), to: minimap2.appendingPathComponent(name)
            )
        }
        let output = root.appendingPathComponent("out/scan.fastq").standardizedFileURL
        let argv = [
            "--by-classifier", "--tool", "taxtriage", "--result", result.path,
            "--sample", "S1", "--accession", "SYN0001.1", "-o", output.path,
        ]
        var cmd = try ExtractReadsSubcommand.parse(argv)
        cmd.testingRawArgs = argv
        try cmd.validate()
        try await cmd.run()
        return output
    }

    private func recordNames(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix("provenance.json") }.sorted()
    }

    private func envelope(at url: URL) throws -> ProvenanceEnvelope {
        try ProvenanceJSON.decoder.decode(ProvenanceEnvelope.self, from: Data(contentsOf: url))
    }
}
