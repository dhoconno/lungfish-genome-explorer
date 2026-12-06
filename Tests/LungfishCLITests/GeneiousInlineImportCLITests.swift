// GeneiousInlineImportCLITests.swift - import geneious refuses an export of only inline sequences and warns beside others
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
@testable import LungfishCLI

/// GENEIOUS-INLINE-SEQUENCE-IMPORTS-NOTHING. The command runs in this process through `ImportStreamCapture`, so the
/// exit code it throws and the lines it prints can be read. Neither case needs a bundle tool.
final class GeneiousInlineImportCLITests: XCTestCase {
    func testAnExportOfOnlyInlineSequencesExitsNonZeroWithTheRefusal() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let command = try ImportCommand.GeneiousSubcommand.parse(
            [try Self.inlineSource(scratch).path, "--project", scratch.project.path]
        )

        let output = try await ImportStreamCapture.capture(in: scratch) { try await command.run() }

        let lines = output.standardOutput + output.standardError
        XCTAssertEqual(output.thrown as? ExitCode, CLIExitCode.workflowError.exitCode, "\(String(describing: output.thrown))")
        XCTAssertTrue(
            lines.contains { $0.hasPrefix("Error: Nothing was imported. Lungfish found 2 alignments stored inline") },
            "\(lines)"
        )
        XCTAssertFalse(lines.contains { $0.hasPrefix("Imported ") }, "\(lines)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.project.appendingPathComponent("Geneious Imports").path))
    }

    func testAnImportThatKeepsArtifactsBesideInlineSequencesExitsZeroAndWarns() async throws {
        let scratch = try ImportStreamCapture.Scratch()
        defer { scratch.remove() }
        let command = try ImportCommand.GeneiousSubcommand.parse(
            [try Self.inlineSource(scratch).path, "--project", scratch.project.path, "--preserve-unsupported"]
        )

        let output = try await ImportStreamCapture.capture(in: scratch) { try await command.run() }

        let lines = output.standardOutput + output.standardError
        XCTAssertNil(output.thrown, "\(lines)")
        XCTAssertTrue(
            lines.contains {
                $0.hasPrefix("Warning: 2 alignments in Plasmids.geneious were not imported because the file stores them inline")
            },
            "\(lines)"
        )
        XCTAssertTrue(lines.contains { $0.hasPrefix("Imported ") }, "\(lines)")
    }

    /// A Geneious export folder of one XML file with two GenBank documents whose residues sit inline in
    /// `<charSequence>`, in the shape of the real LACV archive (Geneious 2023.2.1).
    private static func inlineSource(_ scratch: ImportStreamCapture.Scratch) throws -> URL {
        let documents = ["pT7 L", "pT7 M"].map { name in
            """
            <geneiousDocument class="com.biomatters.geneious.publicapi.implementations.DefaultAlignmentDocument" version="1.3-11">
              <hiddenFields><cache_name>\(name)</cache_name></hiddenFields>
              <originalElement><XMLSerialisableRootElement>
                <name>\(name)</name>
                <sequenceAnnotations/>
                <charSequence>ACGTACGT</charSequence>
              </XMLSerialisableRootElement></originalElement>
            </geneiousDocument>
            """
        }
        try scratch.write(
            "inputs/Inline/Plasmids.geneious",
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<geneious version=\"2023.2.1\" minimumVersion=\"7.1\">\n"
                + documents.joined(separator: "\n") + "\n</geneious>\n"
        )
        return scratch.root.appendingPathComponent("inputs/Inline", isDirectory: true)
    }
}
