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
}
