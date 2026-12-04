// GeneiousDamagedArchiveWordsTests.swift - a damaged .geneious archive is refused in words that say what to do
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishWorkflow
@testable import LungfishApp

/// GENEIOUS-DAMAGED-ZIP-UNZIP-WORDS. A damaged `.geneious` file that starts with `PK` goes to the archive route, and
/// its refusal led with the raw `/usr/bin/unzip ...` command and the tool's stderr, which say nothing to try.
final class GeneiousDamagedArchiveWordsTests: XCTestCase {
    func testADamagedGeneiousArchiveLeadsWithWordsThatSayWhatToDo() async throws {
        let root = try GeneiousRefusalFixtures.scratch(self)
        let projectURL = try GeneiousRefusalFixtures.project(in: root)
        let file = root.appendingPathComponent("x.geneious")
        try (Data("PK\u{3}\u{4}".utf8) + Data("this is not the rest of a zip file".utf8)).write(to: file)

        do {
            let result = try await stageTestService().importGeneiousExport(sourceURL: file, projectURL: projectURL)
            XCTFail("A damaged archive must be refused, not report \(result.collectionURL.lastPathComponent).")
        } catch {
            let words = error.localizedDescription
            let lead = words.components(separatedBy: ". ").first ?? words
            XCTAssertTrue(words.contains("damaged"), "The words must say the file may be damaged: \(words)")
            XCTAssertFalse(lead.contains("/usr/bin/unzip"), "The lead sentence must not be the tool's command: \(words)")
            XCTAssertTrue(lead.contains("x.geneious"), "The lead sentence must name the file: \(words)")
        }
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: projectURL.appendingPathComponent("Geneious Imports").path),
            "A refused import must make no output folder."
        )
    }
}
