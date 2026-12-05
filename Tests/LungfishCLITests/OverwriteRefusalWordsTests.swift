// OverwriteRefusalWordsTests.swift - The writers that said "Use --force to overwrite" say that nothing was written
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
import LungfishTestSupport
@testable import LungfishCLI

/// Lane W3C-5, row FORCE-REFUSAL-WORDS-OTHER-COMMANDS. MSA, MSA distance, discriminating sites, genotype export, tree,
/// tree infer, convert and the viewer exports refused an output that exists with "Output file already exists: <path>.
/// Use --force to overwrite.", which gives no cause. They now use the words of the one-file writers of `OutputOptions`
/// (lane X10-1): nothing was written, choose another output to keep it, and `--force` last, for the command line. Each
/// site keeps the error it threw, so its exit code is as before.
final class OverwriteRefusalWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "overwrite-refusal-words")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    /// The words of a refused output, with `noun` naming what the output is.
    private static func words(_ path: String, noun: String = "file") -> String {
        "Output \(noun) \(path) already exists, so nothing was written. Choose a different output \(noun) to keep it. "
            + "To replace it, add --force on the command line."
    }

    private func existingFile(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try "earlier\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// `msa distance` refuses the output before it loads the bundle, so no bundle is needed.
    func testMSADistanceRefusesAnExistingOutputSayingNothingWasWritten() throws {
        let output = try existingFile("matrix.tsv")
        let command = try MSACommand.DistanceSubcommand.parse([
            root.appendingPathComponent("no-such.lungfishmsa").path, "--output", output.path,
        ])

        XCTAssertThrowsError(try command.executeForTesting { _ in }) { error in
            XCTAssertTrue(error is ValidationError, "the throw type, and so the exit code, stays: \(error)")
            let message = CLIFailureWords.describe(error)
            XCTAssertTrue(message.contains("so nothing was written"), message)
            XCTAssertEqual(message, Self.words(output.path))
        }
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "earlier\n", "the earlier file is kept")
    }

    /// `convert` keeps its write failure, which exits as an output error, with the words as its reason. The error names
    /// the path, so the reason leaves it out and the line holds it once.
    func testConvertRefusesAnExistingOutputSayingNothingWasWritten() async throws {
        let input = root.appendingPathComponent("input.fa")
        try ">a\nACGT\n".write(to: input, atomically: true, encoding: .utf8)
        let output = try existingFile("output.fa")
        let command = try ConvertCommand.parse([input.path, "--to", output.path, "--quiet"])

        do {
            try await command.run()
            XCTFail("an existing output must be refused without --force")
        } catch CLIError.outputWriteFailed(let path, let reason) {
            XCTAssertEqual(path, output.path)
            XCTAssertEqual(
                reason,
                "Output file already exists, so nothing was written. Choose a different output file to keep it. "
                    + "To replace it, add --force on the command line."
            )
            let line = CLIError.outputWriteFailed(path: path, reason: reason)
            XCTAssertEqual(line.errorDescription?.components(separatedBy: output.path).count, 2, "the path once")
            XCTAssertEqual(line.exitCode, .outputError)
        }
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "earlier\n", "the earlier file is kept")
    }

    /// The viewer exports share one check, which keeps its refusal type and so exits 3.
    func testViewerExportRefusesAnExistingOutputSayingNothingWasWritten() throws {
        let output = try existingFile("table.tsv")

        XCTAssertThrowsError(try ViewerExportLeaf.refuseUnsafeOutput(output, inputs: [], force: false)) { error in
            XCTAssertEqual(error as? ViewerExportRefusal, ViewerExportRefusal(Self.words(output.path)))
        }
        XCTAssertNoThrow(try ViewerExportLeaf.refuseUnsafeOutput(output, inputs: [], force: true), "--force still replaces")
    }
}
