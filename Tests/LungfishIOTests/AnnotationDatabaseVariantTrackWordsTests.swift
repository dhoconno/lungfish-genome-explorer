// AnnotationDatabaseVariantTrackWordsTests.swift - A variant track left out of a bundle is called a variant track
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// VARIANT-TRACK-LEFTOUT-WORDS-SAY-ANNOTATION (S3, backlog-zero NEWERDB). The one `LeftOutTrack` had no kind, so a variant
// track that an extraction left out was called an annotation track, its annotation database was said to be missing, and
// the person was told to import those annotations again, which does not bring the variants back. The track now says it is
// a variant track with a remedy of its own, and a variant database a newer version of Lungfish made says to update
// Lungfish. The kind is read from JSON, so the cases decode the JSON a run writes.

import XCTest
import LungfishIO

final class AnnotationDatabaseVariantTrackWordsTests: XCTestCase {
    private func decode(_ json: String) throws -> [AnnotationDatabase.LeftOutTrack] {
        try JSONDecoder().decode([AnnotationDatabase.LeftOutTrack].self, from: Data(json.utf8))
    }

    func testAVariantTrackIsCalledAVariantTrackInItsLineAndInTheSummary() throws {
        let variants = try decode(#"[{"id":"v1","name":"calls a","isVariantTrack":true},{"id":"v2","name":"calls b","isVariantTrack":true}]"#)

        XCTAssertEqual(
            variants[0].line(notIn: "bundle"),
            "calls a: its variant database is missing or cannot be read, so its variants are not in this bundle."
        )
        XCTAssertEqual(
            AnnotationDatabase.LeftOutWords.summary(variants, notIn: "bundle"),
            "2 variant tracks are not in this bundle, because their variant databases are missing or cannot be read: "
                + "calls a, calls b. Reopen the bundle, and if this repeats, import those variants again. Then extract again."
        )
    }

    /// An annotation track and a variant track each get their own sentence and remedy, the annotation tracks first, and a
    /// variant database made by a newer version says to update Lungfish.
    func testAnAnnotationTrackAndANewerVariantTrackEachGetTheirOwnSentenceAndRemedy() throws {
        let tracks = try decode(
            #"[{"id":"g","name":"genes"},{"id":"v","name":"calls","isVariantTrack":true,"madeByNewerVersion":true}]"#
        )

        XCTAssertEqual(
            tracks[1].line(notIn: "bundle"),
            "calls: its variant database was made by a newer version of Lungfish, so its variants are not in this bundle."
        )
        XCTAssertEqual(
            AnnotationDatabase.LeftOutWords.summary(tracks, notIn: "bundle"),
            "1 annotation track is not in this bundle, because its annotation database is missing or cannot be read: genes. "
                + "Reopen the bundle, and if this repeats, import those annotations again. "
                + "1 variant track is not in this bundle, because its variant database was made by a newer version of "
                + "Lungfish: calls. Update Lungfish and open the bundle again. Then extract again."
        )
    }
}
