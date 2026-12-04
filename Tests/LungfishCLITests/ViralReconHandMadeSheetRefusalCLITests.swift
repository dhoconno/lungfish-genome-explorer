// ViralReconHandMadeSheetRefusalCLITests.swift - A samplesheet row that viralrecon refuses is refused before the run bundle is written (X4-3)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow
import XCTest

final class ViralReconHandMadeSheetRefusalCLITests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("viralrecon-hand-made-sheet-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // The CLI standardizes every path it records (/var -> /private/var).
        root = root.resolvingSymlinksInPath()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A stand-in engine that counts the launches of Nextflow.
    private final class StandInRunner: NFCoreWorkflowProcessRunning, @unchecked Sendable {
        private(set) var launches = 0

        func waitForDocker(profile: String, progress: (@Sendable (Double, String) -> Void)?) async throws {}

        func runNextflow(_ launch: NFCoreWorkflowLaunch) async throws -> NFCoreWorkflowProcessResult {
            launches += 1
            return NFCoreWorkflowProcessResult(exitCode: 0, standardOutput: "", standardError: "")
        }
    }

    private func command(input: URL, runBundleURL: URL) throws -> RunSubcommand {
        let results = root.appendingPathComponent("results", isDirectory: true)
        return try RunSubcommand.parse([
            "nf-core/viralrecon",
            "--executor", "docker",
            "--input", input.path,
            "--results-dir", results.path,
            "--expected-output", results.path,
            "--bundle-path", runBundleURL.path,
            "--version", "3.0.0",
            "--param", "protocol=amplicon",
            "--quiet",
        ])
    }

    /// Three reads whose names pair with no other, so the run keeps the row single-end and splits nothing.
    private func writeSingleEndFASTQ(named name: String) throws -> URL {
        let url = root.appendingPathComponent("\(name).fastq")
        let records = (1...3).map { "@read\($0)\nACGTACGTAC\n+\nIIIIIIIIII\n" }.joined()
        try records.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func gzipInPlace(_ url: URL) throws -> URL {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-f", url.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return URL(fileURLWithPath: url.path + ".gz")
    }

    /// One gzip interleaved FASTQ file whose metadata names the platform, as an import leaves it. A samplesheet row
    /// that names it alone is split into R1 and R2 inside the run, which is what makes the late writer run.
    private func writeInterleavedIlluminaFile(named name: String, pairCount: Int) throws -> URL {
        let bundle = try InterleavedFASTQFixture.writeBundle(named: name, in: root, pairCount: pairCount, naming: .casava)
        var metadata = try XCTUnwrap(FASTQMetadataStore.load(for: bundle.fastqURL))
        metadata.sequencingPlatform = .illumina
        let compressed = try gzipInPlace(bundle.fastqURL)
        try? FileManager.default.removeItem(at: FASTQMetadataStore.metadataURL(for: bundle.fastqURL))
        FASTQMetadataStore.save(metadata, for: compressed)
        return compressed
    }

    /// Runs a samplesheet of `rows` and expects the refusal in `words`, with nothing written for the run.
    private func assertRefused(
        _ rows: [String],
        _ words: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let sheet = root.appendingPathComponent("samplesheet.csv")
        try (["sample,fastq_1,fastq_2"] + rows).joined(separator: "\n").appending("\n")
            .write(to: sheet, atomically: true, encoding: .utf8)
        let runBundleURL = root.appendingPathComponent("viralrecon.lungfishrun", isDirectory: true)
        let runner = StandInRunner()

        do {
            try await command(input: sheet, runBundleURL: runBundleURL).run(nfCoreRunner: runner)
            XCTFail("expected the samplesheet to be refused", file: file, line: line)
        } catch let error as CLIError {
            XCTAssertEqual(error.localizedDescription, words, file: file, line: line)
            // A refusal before anything is written exits 3 (ADDING-AN-OPERATION.md:185).
            XCTAssertEqual(error.exitCode, .inputError, file: file, line: line)
        } catch {
            XCTFail("expected the refusal in words as a CLIError, got \(error)", file: file, line: line)
        }

        XCTAssertEqual(runner.launches, 0, "Nextflow never started", file: file, line: line)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: runBundleURL.appendingPathComponent("manifest.json").path),
            "no run bundle was written",
            file: file,
            line: line
        )
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: runBundleURL.appendingPathComponent("inputs").path),
            "no pairing record was written",
            file: file,
            line: line
        )
    }

    // VIRALRECON-SPACED-NAME-LATE-REFUSALS (S3). A paired row whose read file name holds a space met its refusal only
    // when the run wrote the paired samplesheet for another row's split read. That was after the run bundle and the
    // pairing record were written and the bundle was marked running, and the error came out bare.
    func testPairedRowWithASpacedReadFileNameIsRefusedBeforeAnyBundleIsWritten() async throws {
        let mate1 = try gzipInPlace(writeSingleEndFASTQ(named: "pair R1"))
        let mate2 = try gzipInPlace(writeSingleEndFASTQ(named: "pair R2"))
        let interleaved = try writeInterleavedIlluminaFile(named: "patient", pairCount: 3)

        try await assertRefused(
            ["paired,\(mate1.path),\(mate2.path)", "patient,\(interleaved.path),"],
            "Validation failed:\n  - The read file “pair R1.fastq.gz” of sample “paired” holds a space in its name, "
                + "and viralrecon's samplesheet does not accept one. Rename the file, "
                + "for example to “pair_R1.fastq.gz”, and run again."
        )
    }

    // The same late path for a row that is not gzip, which `writeIlluminaSamplesheet` refuses for every row that the
    // run does not split.
    func testRowThatIsNotGzipIsRefusedBeforeAnyBundleIsWritten() async throws {
        let plain = try writeSingleEndFASTQ(named: "plain")
        let interleaved = try writeInterleavedIlluminaFile(named: "patient", pairCount: 3)

        try await assertRefused(
            ["plain,\(plain.path),", "patient,\(interleaved.path),"],
            "Validation failed:\n  - The read file “plain.fastq” does not end in .fastq.gz or .fq.gz, "
                + "which viralrecon's samplesheet requires. Compress a plain FASTQ file with gzip, "
                + "or rename a gzip file to end in .fastq.gz, and run again."
        )
    }

    // A row of one file was left alone by the writer, because the run may split it and the split names its halves
    // without a space. A one-file row that the run does not split went to viralrecon as named, and viralrecon refused
    // it after launch in its own words.
    func testOneFileRowWithASpacedReadFileNameIsRefusedBeforeAnyBundleIsWritten() async throws {
        let solo = try gzipInPlace(writeSingleEndFASTQ(named: "solo reads"))

        try await assertRefused(
            ["solo,\(solo.path),"],
            "Validation failed:\n  - The read file “solo reads.fastq.gz” of sample “solo” holds a space in its name, "
                + "and viralrecon's samplesheet does not accept one. Rename the file, "
                + "for example to “solo_reads.fastq.gz”, and run again."
        )
    }
}
