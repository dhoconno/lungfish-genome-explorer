// GeneiousPlainXMLSourceTests.swift - a file named .geneious that is not a zip archive is read as a plain export
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishWorkflow
@testable import LungfishApp

/// GENEIOUS-PLAIN-XML-UNZIP-WORDS. The scanner took every `.geneious` path for a zip archive, so a plain XML export
/// with that name failed with the words of `unzip`, which do not say what to try.
final class GeneiousPlainXMLSourceTests: XCTestCase {
    /// A plain XML file whose only sequences are inline is read as a plain export, so it gets the inline refusal
    /// that says what to do, as the same XML does inside a folder.
    func testAPlainXMLFileNamedDotGeneiousIsReadAsAPlainExport() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let file = root.appendingPathComponent("Plasmids.geneious")
        try GeneiousRefusalFixtures.inlineSequenceXML(name: "pT7 L").write(to: file, atomically: true, encoding: .utf8)

        do {
            let result = try await stageTestService().importGeneiousExport(sourceURL: file, projectURL: projectURL)
            XCTFail("An export of only inline sequences must be refused, not report \(result.collectionURL.lastPathComponent).")
        } catch let error as GeneiousImportScannerError {
            XCTAssertEqual(error, .onlyInlineSequences(count: 1))
        } catch {
            XCTFail("A plain XML file must be read as a plain export, not handed to unzip: \(error.localizedDescription)")
        }
    }

    /// A file that is neither a zip archive nor Geneious XML is refused in words that say what to do.
    func testAFileNamedDotGeneiousThatIsNeitherAZipNorGeneiousXMLIsRefusedInWords() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let file = root.appendingPathComponent("Notes.geneious")
        try "These are notes, not a Geneious export.\n".write(to: file, atomically: true, encoding: .utf8)

        do {
            let result = try await stageTestService().importGeneiousExport(sourceURL: file, projectURL: projectURL)
            XCTFail("A file with nothing to read must be refused, not report \(result.collectionURL.lastPathComponent).")
        } catch {
            let words = error.localizedDescription
            XCTAssertFalse(words.contains("unzip"), "The words of the archive tool say nothing to try: \(words)")
            XCTAssertTrue(words.hasPrefix("Nothing was imported."), words)
            XCTAssertTrue(words.contains("GenBank"), "The words must say what to do: \(words)")
        }
    }
}
