// RNASeqCellsDatabaseOpenWordsTests.swift - A cells.sqlite that will not open says why in words a person can act on (X9-5, RNASEQ-SC-SQLITE-WORDS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// "SQLite could not open it" named the library and not the moved folder. A result folder that moved, or whose volume went,
// leaves no cells.sqlite where the manifest says it is, so the words name the file, say what likely happened and say what
// to do. Both read routes use the same words, the table's open (`RNASeqCellsDatabase.init(url:)`) and the one-shot reads of
// the summary (`withReadOnlyHandle`).

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishIO

final class RNASeqCellsDatabaseOpenWordsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "x9-5-sqlite-words") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    private static let words = "The RNA-seq result's file cells.sqlite could not be read: it is missing or cannot be opened, as when the "
        + "result's folder moved. Move the result back, or open it again"

    func testOpeningACellsFileThatIsNotThereNamesTheFileAndSaysWhatToDo() {
        let missing = root.appendingPathComponent(RNASeqCellsDatabase.filename)
        XCTAssertThrowsError(try RNASeqCellsDatabase(url: missing)) { error in
            XCTAssertEqual(error.localizedDescription, Self.words)
        }
    }

    func testTheSummarysOneShotReadsSayTheSame() {
        let missing = root.appendingPathComponent(RNASeqCellsDatabase.filename)
        XCTAssertThrowsError(try RNASeqCellsDatabase.rankSteps(inFileAt: missing)) { error in
            XCTAssertEqual(error.localizedDescription, Self.words)
        }
        XCTAssertThrowsError(try RNASeqCellsDatabase.bins(of: .umis, inFileAt: missing)) { error in
            XCTAssertEqual(error.localizedDescription, Self.words)
        }
    }

    func testTheCellMapsOwnFileSaysTheSameWords() {
        let missing = root.appendingPathComponent(RNASeqCellMap.filename)
        XCTAssertThrowsError(try RNASeqCellMapDatabase.withHandle(missing) { _ in 0 }) { error in
            XCTAssertEqual(error.localizedDescription,
                           Self.words.replacingOccurrences(of: RNASeqCellsDatabase.filename, with: RNASeqCellMap.filename))
        }
    }
}
