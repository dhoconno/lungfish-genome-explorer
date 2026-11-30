// AnnotationLeftOutBatchGroupingTests.swift - The batch export names the tracks of each file together
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// BATCH-LEFTOUT-SENTENCE-LONG (S4, backlog-zero W5-5). The batch export's alert and row detail listed `name (file)` for
// every left-out track, so two files that each lack tracks a and b read "a (one.fa), b (one.fa), a (two.fa), b (two.fa)".
// The tracks of one file are now named together and followed by the file once, "a, b (one.fa); a, b (two.fa)".

import XCTest
@testable import LungfishApp
import LungfishIO

@MainActor
final class AnnotationLeftOutBatchGroupingTests: XCTestCase {
    private let a = AnnotationDatabase.LeftOutTrack(id: "a", name: "a")
    private let b = AnnotationDatabase.LeftOutTrack(id: "b", name: "b")

    func testTwoFilesThatEachLackTheSameTwoTracksNameTheFileOncePerGroup() throws {
        let words = try XCTUnwrap(AppDelegate.batchSequenceExportLeftOutWords([("one.fa", [a, b]), ("two.fa", [a, b])]))

        XCTAssertEqual(
            words,
            "4 annotation tracks are not in their files, because their annotation databases are missing or cannot be read: "
                + "a, b (one.fa); a, b (two.fa). "
                + "Reopen the bundle, and if this repeats, import those annotations again. Then export again."
        )
    }

    /// A file that lost nothing has no group, and one lost track keeps the singular words.
    func testAFileThatLostNothingHasNoGroupAndOneLostTrackKeepsTheSingularWords() throws {
        let words = try XCTUnwrap(AppDelegate.batchSequenceExportLeftOutWords([("healthy.fa", []), ("one.fa", [a])]))

        XCTAssertEqual(
            words,
            "1 annotation track is not in its file, because its annotation database is missing or cannot be read: "
                + "a (one.fa). Reopen the bundle, and if this repeats, import those annotations again. Then export again."
        )
    }

    /// W5-5 review SF-1 (ANNOTATION-DB-OPEN-REASON-DROPPED). The tracks of the batch come from convert's JSON and carry
    /// `madeByNewerVersion`, so a database a newer version of Lungfish made says to update Lungfish, in a batch of its own
    /// and in a batch that also lost a track to a missing file, and the other kind keeps the import-again words.
    func testANewerDatabaseSaysToUpdateLungfishAndNotToImportAgain() throws {
        let newer = AnnotationDatabase.LeftOutTrack(id: "n", name: "n", madeByNewerVersion: true)
        let only = try XCTUnwrap(AppDelegate.batchSequenceExportLeftOutWords([("one.fa", [newer])]))
        XCTAssertEqual(
            only,
            "1 annotation track is not in its file, because its annotation database was made by a newer version of "
                + "Lungfish: n (one.fa). Update Lungfish and open the bundle again. Then export again."
        )
        let mixed = try XCTUnwrap(AppDelegate.batchSequenceExportLeftOutWords([("one.fa", [a, newer]), ("two.fa", [b])]))
        XCTAssertEqual(
            mixed,
            "2 annotation tracks are not in their files, because their annotation databases are missing or cannot be read: "
                + "a (one.fa); b (two.fa). Reopen the bundle, and if this repeats, import those annotations again. "
                + "1 annotation track is not in its file, because its annotation database was made by a newer version of "
                + "Lungfish: n (one.fa). Update Lungfish and open the bundle again. Then export again."
        )
    }
}
