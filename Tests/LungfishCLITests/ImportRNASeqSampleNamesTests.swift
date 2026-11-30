// ImportRNASeqSampleNamesTests.swift - The sample ids of salmon folders that share a name, and the words of the single-cell import (backlog zero lane W11-2)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import ArgumentParser
import Foundation
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishCLI
@testable import LungfishWorkflow

/// RNASEQ-IMPORT-SAME-FOLDER-NAMES, RNASEQ-IMPORT-SC-WARNINGS-NOT-SHOWN and COUNT-OF-ONE-SC-IMPORT.
final class ImportRNASeqSampleNamesTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "import-rnaseq-names") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// A copy of the fixture's first salmon folder at `path` under the scratch folder, with the folders above it made.
    private func salmonFolder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let run = try XCTUnwrap(RNASeqFixtures.salmonRunIDs.first)
        try FileManager.default.copyItem(at: try RNASeqFixtures.salmonRun(run), to: url)
        return url
    }

    private func plan(_ inputs: [URL], sheet: URL? = nil) -> ImportCommand.RNASeqSubcommand.Plan {
        .init(inputs: inputs, isTable: false, unit: .estimated, tx2gene: nil, sheet: sheet, name: "names", command: [], explicit: [:])
    }

    // MARK: - Salmon folders that share a last name (RNASEQ-IMPORT-SAME-FOLDER-NAMES)

    /// `S1/quant` and `S2/quant` share the name `quant`, so each is the sample of its parent folder's name. Today the
    /// import is refused as `The sample quant appears twice`.
    func testFoldersThatShareALastNameTakeTheirParentFoldersNames() throws {
        let folders = [try salmonFolder("S1/quant"), try salmonFolder("S2/quant")]
        let (request, _, summary) = try plan(folders).request()
        XCTAssertEqual(request.samples.map(\.id), ["S1", "S2"])
        XCTAssertEqual(Set(request.sourceFiles.compactMap(\.sample)), ["S1", "S2"])
        XCTAssertTrue(summary.hasPrefix("2 salmon folders and "), summary)
    }

    /// The folders that share no name keep their own: `A/quant` and `B/quant` give A and B, and `C` stays C.
    func testAFolderOfAnotherNameKeepsItsOwnName() throws {
        let folders = [try salmonFolder("A/quant"), try salmonFolder("B/quant"), try salmonFolder("C")]
        let (request, _, _) = try plan(folders).request()
        XCTAssertEqual(request.samples.map(\.id), ["A", "B", "C"])
    }

    /// The sheet matches the id so made: its `run` column names `S1` and `S2`, and its `sample` column renames them.
    func testTheSheetMatchesTheIDMadeFromTheParentFolder() throws {
        let folders = [try salmonFolder("S1/quant"), try salmonFolder("S2/quant")]
        let sheet = root.appendingPathComponent("samples.tsv")
        try "sample\trun\ntreated\tS1\nuntreated\tS2\n".write(to: sheet, atomically: true, encoding: .utf8)
        let (request, _, _) = try plan(folders, sheet: sheet).request()
        XCTAssertEqual(request.samples.map(\.id), ["treated", "untreated"])
        XCTAssertEqual(request.samples.map(\.runs), [["S1"], ["S2"]])
    }

    /// `X/A/quant` and `Y/A/quant` repeat the parent's name too, so the import is refused in words that name both paths
    /// and the id they would share.
    func testFoldersWhoseParentsShareANameAreRefusedNamingBothPaths() throws {
        let first = try salmonFolder("X/A/quant")
        let second = try salmonFolder("Y/A/quant")
        XCTAssertThrowsError(try plan([first, second]).request()) { error in
            let words = error.localizedDescription
            XCTAssertTrue(error is RNASeqImportError, "\(error)")
            XCTAssertTrue(words.contains(first.path), words)
            XCTAssertTrue(words.contains(second.path), words)
            XCTAssertTrue(words.contains("the sample A"), words)
        }
    }

    /// A folder named for another's parent repeats that id as well: `P/quant` is P, and so is the folder `elsewhere/P`.
    func testAFolderNamedForAnotherFoldersParentIsRefusedNamingBothPaths() throws {
        let first = try salmonFolder("P/quant")
        let second = try salmonFolder("Q/quant")
        let third = try salmonFolder("elsewhere/P")
        XCTAssertThrowsError(try plan([first, second, third]).request()) { error in
            let words = error.localizedDescription
            XCTAssertTrue(words.contains(first.path), words)
            XCTAssertTrue(words.contains(third.path), words)
            XCTAssertFalse(words.contains(second.path), "the folder that gives a sample of its own is not named: \(words)")
        }
    }
}
