// FolderNameFoldTests.swift - The case fold that keeps a batch's sample folders apart is the volume's fold
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog zero wave 2, lane X4-4, row FOLDER-NAME-FOLD-IS-LOWERCASED (md:56). The fold was `lowercased()`, so names
// that a case-insensitive volume calls one name could still get two folder names. The fold is the canonical mapping,
// then case folding. Folder names are compared as UTF-8 bytes, because Swift's own `==` calls NFC and NFD one string
// and would hide a spelling difference.

import XCTest
@testable import LungfishWorkflow

final class FolderNameFoldTests: XCTestCase {
    /// Pairs the volume folds to one name. The second of each takes the next suffix.
    private static let oneNameOnTheVolume: [(first: String, second: String, why: String)] = [
        ("\u{03C3}1", "\u{03C2}1", "small sigma and final sigma"),
        ("\u{03A3}1", "\u{03C2}1", "capital sigma and final sigma"),
        ("\u{00E9}1", "e\u{0301}1", "NFC and NFD spellings of one name"),
        ("\u{00C9}1", "e\u{0301}1", "NFC capital and NFD small"),
    ]

    private static let asciiIDs = ["Run-1.A", "run-1.a", "RUN-1.A", "Run 1", "run_1", "Run_1"]
    private static let asciiFolders = ["Run-1.A", "run-1.a-2", "RUN-1.A-3", "Run_1", "run_1-2", "Run_1-3"]

    private func bytes(_ names: [String]) -> [[UInt8]] {
        names.map { Array($0.utf8) }
    }

    func testSampleFolderNamingGivesNamesTheVolumeFoldsToOneNameTwoFolderNames() {
        for pair in Self.oneNameOnTheVolume {
            var used = Set<String>()
            let names = [pair.first, pair.second]
                .map { SampleFolderNaming.uniqueDirectoryName(for: $0, usedNames: &used) }

            XCTAssertEqual(bytes(names), bytes([pair.first, pair.second + "-2"]), pair.why)
        }
    }

    func testViralReconSplitFoldersGiveNamesTheVolumeFoldsToOneNameTwoFolderNames() {
        for pair in Self.oneNameOnTheVolume {
            var used = Set<String>()
            let names = [pair.first, pair.second]
                .map { ViralReconReadPairing.uniqueDirectoryName(for: $0, usedNames: &used) }

            XCTAssertEqual(bytes(names), bytes([pair.first, pair.second + "-2"]), pair.why)
        }
    }

    // ASCII names get the folder names they had: the fold of an ASCII name is its lowercase form.
    func testAsciiNamesKeepTheFolderNamesTheyHad() {
        var shared = Set<String>()
        let sharedNames = Self.asciiIDs.map { SampleFolderNaming.uniqueDirectoryName(for: $0, usedNames: &shared) }
        XCTAssertEqual(sharedNames, Self.asciiFolders)
        XCTAssertEqual(shared, Set(Self.asciiFolders.map { $0.lowercased() }), "each name is held under its lowercase key")

        var split = Set<String>()
        let splitNames = Self.asciiIDs.map { ViralReconReadPairing.uniqueDirectoryName(for: $0, usedNames: &split) }
        XCTAssertEqual(splitNames, Self.asciiFolders)
        XCTAssertEqual(split, Set(Self.asciiFolders.map { $0.lowercased() }))
    }
}
