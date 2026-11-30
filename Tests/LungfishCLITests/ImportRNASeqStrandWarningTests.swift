// ImportRNASeqStrandWarningTests.swift - `import rnaseq` tells a person what its record says about -l A (backlog-zero lane X2-3, SALMON-STRAND-WARNING-RECORD-ONLY)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishCLI

/// SALMON-STRAND-WARNING-RECORD-ONLY: under `-l A` salmon detects each sample's strand, and when two samples detected two
/// strands the record's route holds a warning that names the samples of each. A person who runs `import rnaseq` read it
/// nowhere but in the record. The command runs in this process through `ImportStreamCapture`, so the lines it prints can
/// be read. Neither case needs a tool.
final class ImportRNASeqStrandWarningTests: XCTestCase {
    func testAnImportOfFoldersThatDetectedTwoStrandsUnderOptionAPrintsTheWarning() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let first = try ImportRNASeqTx2GeneNATests.salmonFolder("S1", in: scratch)
        let second = try ImportRNASeqTx2GeneNATests.salmonFolder("S2", in: scratch, detected: "ISR")
        let command = try ImportCommand.RNASeqSubcommand.parse(
            [first.path, second.path, "--project", scratch.project.path, "--name", "strands"])

        let output = try await ImportStreamCapture.capture(in: scratch) { try await command.run() }

        XCTAssertNil(output.thrown, "\(output.standardError)")
        XCTAssertEqual(ImportRNASeqTx2GeneNATests.results(in: scratch.project).count, 1, "\(output.standardError)")
        XCTAssertTrue(
            output.standardError.contains(
                "Warning: salmon ran with -l A and detected more than one strand: SR in S2; U in S1. "
                    + "Check that these libraries were made the same way before you compare them."),
            "\(output.standardError)")
    }

    /// Detected types of one strand are no warning, so a clean import prints none.
    func testAnImportOfFoldersOfOneStrandPrintsNoWarning() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let first = try ImportRNASeqTx2GeneNATests.salmonFolder("S1", in: scratch)
        let second = try ImportRNASeqTx2GeneNATests.salmonFolder("S2", in: scratch)
        let command = try ImportCommand.RNASeqSubcommand.parse(
            [first.path, second.path, "--project", scratch.project.path, "--name", "one-strand"])

        let output = try await ImportStreamCapture.capture(in: scratch) { try await command.run() }

        XCTAssertNil(output.thrown, "\(output.standardError)")
        XCTAssertFalse(output.standardError.contains { $0.hasPrefix("Warning:") }, "\(output.standardError)")
    }
}
