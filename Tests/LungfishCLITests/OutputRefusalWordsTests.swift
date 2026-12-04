// OutputRefusalWordsTests.swift - The refusals of an output that already exists say what holds it and what to do
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishCLI

/// Lane X10-1, row STEM-REFUSAL-WORDS. Three sets of words named a flag and nothing else. `fastq demultiplex` said
/// "pass --replace", the writers of one output file said "Use --force to overwrite", and `fastq deacon-ribo` named no
/// refusal at all, since a rerun for a second dataset of one name replaced the earlier norrna file with no words. Each
/// refusal now says that nothing was written and leads with the way a person in the window can act on, which is a new or
/// empty folder. The flag comes last, for the command line.
final class OutputRefusalWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "output-refusal-words")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// `fastq demultiplex` into a folder that holds earlier results.
    func testDemultiplexRefusalSaysNothingWasWrittenAndLeadsWithANewFolder() throws {
        let output = root.appendingPathComponent("demux-out", isDirectory: true)
        try FileManager.default.createDirectory(
            at: output.appendingPathComponent("barcode01.lungfishfastq"), withIntermediateDirectories: true
        )
        try "{}".write(to: output.appendingPathComponent("demux-manifest.json"), atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try FastqDemultiplexSubcommand.checkOutputDirectory(output, replace: false)) { error in
            XCTAssertEqual(
                "\(error)",
                "Output folder \(output.path) already holds 2 item(s) (barcode01.lungfishfastq, demux-manifest.json), "
                    + "so nothing was written. Choose a new or empty output folder to keep them. "
                    + "To delete them and run again, add --replace on the command line."
            )
        }
    }

    /// The writers of one output file (`OutputOptions`, shared with `GzipOutputOptions`).
    func testOutputFileRefusalSaysNothingWasWrittenAndLeadsWithAnotherFile() throws {
        let file = root.appendingPathComponent("reads.fastq")
        try "@r\nA\n+\nI\n".write(to: file, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try OutputOptions.validateOutputPath(file.path, force: false)) { error in
            XCTAssertEqual(
                "\(error)",
                "Output file \(file.path) already exists, so nothing was written. Choose a different output file to keep it. "
                    + "To replace it, add --force on the command line."
            )
        }
        XCTAssertNoThrow(try OutputOptions.validateOutputPath(file.path, force: true), "--force still replaces")
    }

    /// `fastq deacon-ribo` run twice into one folder for two datasets of one name. The second run names the first run's
    /// file `sample.norrna.fastq` too. It is refused before the database is read or a tool starts, in the words of the
    /// demultiplex refusal without the flag, since this command has none, and the earlier file is as it was. It is a refusal, so
    /// it is a `CLIError.validationFailed`, which exits 3 and prints no Usage block (X10-1 SF1).
    func testDeaconRiboRefusesToReplaceTheFileOfAnEarlierRun() async throws {
        let dataset = root.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: dataset, withIntermediateDirectories: true)
        let input = dataset.appendingPathComponent("sample.fastq")
        try "@r1\nACGTACGTAC\n+\nIIIIIIIIII\n@r2\nTTGGCCAATT\n+\nIIIIIIIIII\n".write(to: input, atomically: true, encoding: .utf8)
        let output = root.appendingPathComponent("ribo-out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let earlier = output.appendingPathComponent("sample.norrna.fastq")
        try "earlier run\n".write(to: earlier, atomically: true, encoding: .utf8)

        do {
            try await FastqDeaconRiboSubcommand.parse([input.path, "-o", output.path]).run()
            XCTFail("the second run was not refused")
        } catch CLIError.validationFailed(let errors) {
            XCTAssertEqual(
                errors,
                ["Output folder \(output.path) already holds 1 item(s) (sample.norrna.fastq), so nothing was written. "
                    + "Choose a new or empty output folder to keep them. To replace them, delete them first."]
            )
        }
        XCTAssertEqual(try String(contentsOf: earlier, encoding: .utf8), "earlier run\n", "the earlier run's file is kept")
    }
}
