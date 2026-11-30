// RNASeqAdoptOutsideProjectWordsTests.swift - The adopt sheet says a folder outside the project does not replay (lane W4-1, RNASEQ-ADOPT-EXTERNAL-NO-REPLAY)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// A folder that comes home from a Linux machine sits outside the project nearly every time, and the adopt writes its own path
// into the result's record, so the recorded command replays from no other place. The import sheets say so
// (`RNASeqImportSheetModel.outsideProjectNote`), and the adopt sheet was silent. The replay itself is the ARCH row
// RNASEQ-IMPORT-EXTERNAL-NO-REPLAY, and this lane changes words only.

import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class RNASeqAdoptOutsideProjectWordsTests: XCTestCase {
    private static let noteID = "rnaseq-adopt-outside-note"
    private let project = URL(fileURLWithPath: "/data/Project.lungfish", isDirectory: true)

    private func note(of folder: URL) throws -> String {
        try RNASeqAdoptSheet(model: RNASeqAdoptSheetModel(folder: folder, projectURL: project)).inspect()
            .find(viewWithAccessibilityIdentifier: Self.noteID).text().string()
    }

    func testTheAdoptSheetSaysWhenTheFolderIsOutsideTheProject() throws {
        let words = try note(of: URL(fileURLWithPath: "/data/returned/run-1", isDirectory: true))
        XCTAssertTrue(words.contains("outside the project"), words)
        XCTAssertTrue(words.contains("by its path"), words)
        XCTAssertTrue(words.contains("does not replay"), words)
    }

    func testAFolderThatOnlyBeginsLikeTheProjectIsOutsideIt() throws {
        let sibling = URL(fileURLWithPath: "/data/Project.lungfish-copy/run-1", isDirectory: true)
        XCTAssertNoThrow(try note(of: sibling), "a path that shares the project's first letters is not inside it")
    }

    func testTheAdoptSheetSaysNothingOfTheProjectWhenTheFolderIsInside() throws {
        let inside = URL(fileURLWithPath: "/data/Project.lungfish/Inputs/run-1", isDirectory: true)
        let inspected = try RNASeqAdoptSheet(model: RNASeqAdoptSheetModel(folder: inside, projectURL: project)).inspect()
        XCTAssertNoThrow(try inspected.find(viewWithAccessibilityIdentifier: "rnaseq-adopt-folder"), "the sheet shows its folder")
        XCTAssertThrowsError(try inspected.find(viewWithAccessibilityIdentifier: Self.noteID), "a folder inside the project replays")
    }
}
