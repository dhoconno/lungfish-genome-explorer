// GeneiousEmptyImportTests.swift - a Geneious import that makes nothing fails and names the kinds it could not read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishWorkflow
@testable import LungfishApp

/// Folders and XML for the Geneious refusal tests. They need no zip tool and no bundle tool.
enum GeneiousRefusalFixtures {
    /// A scratch folder that the test removes when it ends.
    static func scratch(_ test: XCTestCase) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("geneious-refusal-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        test.addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    /// An empty project folder inside `root`.
    static func project(in root: URL) throws -> URL {
        let url = root.appendingPathComponent("Project.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// One Geneious XML file with one document of `documentClass`, which holds no sequence the import reads.
    static func documentXML(documentClass: String, name: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <geneious version="2023.2.1" minimumVersion="7.1">
          <geneiousDocument class="\(documentClass)" version="1.0">
            <hiddenFields><cache_name>\(name)</cache_name></hiddenFields>
          </geneiousDocument>
        </geneious>
        """
    }

    /// One Geneious XML file with one GenBank document whose residues sit inline in `<charSequence>`, in the shape of
    /// the real LACV archive (Geneious 2023.2.1).
    static func inlineSequenceXML(name: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <geneious version="2023.2.1" minimumVersion="7.1">
        <geneiousDocument class="com.biomatters.plugins.ncbi.documents.GenBankNucleotideSequence" version="1.3-11">
          <hiddenFields><cache_name>\(name)</cache_name></hiddenFields>
          <originalElement><XMLSerialisableRootElement>
            <name>\(name)</name>
            <sequenceAnnotations/>
            <charSequence>ACGTACGT</charSequence>
          </XMLSerialisableRootElement></originalElement>
        </geneiousDocument>
        </geneious>
        """
    }
}

/// GENEIOUS-EMPTY-IMPORT-EXITS-0. An import that makes no bundle and keeps no artifact, and that holds no inline
/// sequence, such as an export of only alignments and trees, reported success with `Native bundles: None` and no
/// warning. It must fail, say which kinds of document it could not read, and leave no empty collection behind.
final class GeneiousEmptyImportTests: XCTestCase {
    func testAnExportOfOnlyUndecodedDocumentKindsFailsAndNamesTheKinds() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try GeneiousRefusalFixtures.documentXML(
            documentClass: "com.biomatters.geneious.publicapi.documents.sequence.DefaultAlignmentDocument",
            name: "Aln"
        ).write(to: source.appendingPathComponent("Alignments.geneious"), atomically: true, encoding: .utf8)
        try GeneiousRefusalFixtures.documentXML(
            documentClass: "com.biomatters.geneious.publicapi.documents.treedocument.DefaultTreeDocument",
            name: "Tree"
        ).write(to: source.appendingPathComponent("Trees.geneious"), atomically: true, encoding: .utf8)

        do {
            let result = try await stageTestService().importGeneiousExport(sourceURL: source, projectURL: projectURL)
            XCTFail("An import that makes nothing must fail, not report \(result.collectionURL.lastPathComponent).")
        } catch {
            let words = error.localizedDescription
            XCTAssertTrue(words.hasPrefix("Nothing was imported."), words)
            XCTAssertTrue(words.contains("alignment (1)"), "The words must name the kinds: \(words)")
            XCTAssertTrue(words.contains("DefaultTreeDocument"), "The words must name the kinds: \(words)")
            XCTAssertTrue(words.contains("GenBank"), "The words must say what to do: \(words)")
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: projectURL.appendingPathComponent("Geneious Imports").path),
            "A refused import must make no output folder."
        )
    }

    /// GENEIOUS-RAW-SOURCE-REFUSAL-NO-FLAG. With only `--preserve-raw-source`, an export of kinds the import cannot
    /// read is refused, and the words must name the flag that keeps those files. The app never passes the raw-source
    /// flag, so its words stay as they were.
    func testARawSourceOnlyRefusalNamesTheFlagThatKeepsTheFiles() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try GeneiousRefusalFixtures.documentXML(
            documentClass: "com.biomatters.geneious.publicapi.documents.sequence.DefaultAlignmentDocument",
            name: "Aln"
        ).write(to: source.appendingPathComponent("Alignments.geneious"), atomically: true, encoding: .utf8)

        do {
            let result = try await stageTestService().importGeneiousExport(
                sourceURL: source,
                projectURL: projectURL,
                options: GeneiousImportOptions(preserveRawSource: true)
            )
            XCTFail("An import that makes nothing must fail, not report \(result.collectionURL.lastPathComponent).")
        } catch {
            let words = error.localizedDescription
            XCTAssertTrue(words.hasPrefix("Nothing was imported."), words)
            XCTAssertTrue(words.contains("--preserve-unsupported"), "The words must name the flag that keeps the files: \(words)")
        }
        let appWords = GeneiousImportScannerError.nothingReadable(
            documentKinds: ["com.biomatters.geneious.publicapi.documents.sequence.DefaultAlignmentDocument": 1]
        ).localizedDescription
        XCTAssertFalse(appWords.contains("--preserve-unsupported"), "The app's words must not change: \(appWords)")
    }

    /// GENEIOUS-NO-REFERENCES-FLAG-WORDS. With `--no-import-references`, an export of only reference FASTA files said
    /// Lungfish found no Geneious documents it can read. The words must say how many files the flag skipped.
    func testANoReferencesRefusalNamesTheSkippedFilesAndTheFlag() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let source = root.appendingPathComponent("Source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try ">ref\nACGT\n".write(to: source.appendingPathComponent("reference.fa"), atomically: true, encoding: .utf8)

        do {
            let result = try await stageTestService().importGeneiousExport(
                sourceURL: source,
                projectURL: projectURL,
                options: GeneiousImportOptions(importStandaloneReferences: false)
            )
            XCTFail("An import that makes nothing must fail, not report \(result.collectionURL.lastPathComponent).")
        } catch {
            let words = error.localizedDescription
            XCTAssertTrue(words.hasPrefix("Nothing was imported."), words)
            XCTAssertTrue(words.contains("1 reference sequence file was skipped"), "The words must count the skipped files: \(words)")
            XCTAssertTrue(words.contains("--no-import-references"), "The words must name the flag: \(words)")
            XCTAssertTrue(words.contains("Leave that flag out to import them."), "The words must name the step: \(words)")
        }
    }

    /// The app shows what the command said. A refusal that read nothing must not tell the person to check that the
    /// export is complete and import it again, since the same file fails the same way.
    @MainActor
    func testTheReportOfAnImportThatReadNothingSaysWhatToDo() {
        let refusals = [
            GeneiousImportScannerError.nothingReadable(
                documentKinds: ["com.biomatters.geneious.publicapi.documents.sequence.DefaultAlignmentDocument": 1]
            ).localizedDescription,
            GeneiousImportScannerError.nothingReadable(documentKinds: [:]).localizedDescription,
        ]
        for refusal in refusals {
            let report = AppFailureReports.importGeneiousExport(CLIApplicationExportImportRunner.RunError.failedEvent(refusal))

            XCTAssertFalse(report.nextStep.contains("complete Geneious export"), "\(refusal) gave: \(report.nextStep)")
            XCTAssertTrue(report.nextStep.contains("FASTA for an alignment"), "The step must say what to do: \(report.nextStep)")
        }
    }
}
