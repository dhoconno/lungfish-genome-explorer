// AnnotationDatabaseNewerSchemaTests.swift - A database of a newer schema is left out with words that say to update Lungfish
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOTATION-DB-OPEN-REASON-DROPPED (S3, backlog-zero W5-5). The reader opened each database with `try?`, so a database
// whose `schema_version` is newer than the one this version reads ("Unsupported schema_version 99; expected 4") was
// left out with the words for a missing file, "import those annotations again", when the fix is to update Lungfish. A
// track left out for that reason now says so. An older schema, a missing file and a file that is not SQLite keep the
// words they had.

import SQLite3
import XCTest
import LungfishIO

final class AnnotationDatabaseNewerSchemaTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnnotationDatabaseNewerSchema-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// Four databases that open. Then `b` is given schema 99, `c` schema 3 and `d` is deleted.
    private func listedTracks() throws -> [AnnotationDatabase.ListedTrack] {
        let tracks = try ["a", "b", "c", "d"].map { id -> AnnotationDatabase.ListedTrack in
            let bed = root.appendingPathComponent("\(id).bed")
            try "chr1\t0\t12\tgene\(id)\t0\t+\t0\t12\t0\t1\t12\t0\tgene\tID=gene\(id);Name=gene\(id)\n"
                .write(to: bed, atomically: true, encoding: .utf8)
            let database = root.appendingPathComponent("\(id).db")
            _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: database)
            return AnnotationDatabase.ListedTrack(id: id, name: "name of \(id)", url: database)
        }
        try setSchemaVersion(99, of: root.appendingPathComponent("b.db"))
        try setSchemaVersion(3, of: root.appendingPathComponent("c.db"))
        try FileManager.default.removeItem(at: root.appendingPathComponent("d.db"))
        return tracks
    }

    private func setSchemaVersion(_ version: Int, of url: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(
            sqlite3_exec(db, "UPDATE db_metadata SET value = '\(version)' WHERE key = 'schema_version'", nil, nil, nil),
            SQLITE_OK
        )
    }

    func testANewerDatabaseSaysToUpdateLungfishAndAnOlderOrMissingOneKeepsTheImportAgainWords() throws {
        let tracks = AnnotationDatabase.openTracks(try listedTracks())

        XCTAssertEqual(tracks.opened.map(\.id), ["a"])
        XCTAssertEqual(tracks.leftOut.map(\.id), ["b", "c", "d"])
        let newer = tracks.leftOut[0]
        XCTAssertEqual(
            newer.line(notIn: "file"),
            "name of b: its annotation database was made by a newer version of Lungfish, so its annotations are not in this file."
        )
        XCTAssertEqual(
            AnnotationDatabase.LeftOutWords.summary([newer], notIn: "file"),
            "1 annotation track is not in this file, because its annotation database was made by a newer version of "
                + "Lungfish: name of b. Update Lungfish and open the bundle again. Then export again."
        )
        XCTAssertEqual(
            AnnotationDatabase.LeftOutWords.summary(Array(tracks.leftOut[1...]), notIn: "file"),
            "2 annotation tracks are not in this file, because their annotation databases are missing or cannot be read: "
                + "name of c, name of d. Reopen the bundle, and if this repeats, import those annotations again. Then export again."
        )
        XCTAssertEqual(
            tracks.leftOut[1].line(notIn: "file"),
            "name of c: its annotation database is missing or cannot be read, so its annotations are not in this file."
        )
    }

    /// The refusal and the not-searched words say it too, and a list of both kinds gives each its own remedy.
    func testTheRefusalTheNotSearchedWordsAndAMixedListSayTheSame() throws {
        let tracks = AnnotationDatabase.openTracks(try listedTracks())
        let newer = tracks.leftOut[0]
        let older = tracks.leftOut[1]

        XCTAssertEqual(
            AnnotationDatabase.LeftOutWords.noneCouldBeRead(sourceName: "Four", [newer]),
            "No annotations could be read from Four. Nothing was written. "
                + "The annotation database of 1 track was made by a newer version of Lungfish: name of b. "
                + "Update Lungfish and open the bundle again."
        )
        XCTAssertEqual(
            AnnotationDatabase.LeftOutWords.notSearched([newer]),
            "1 annotation track was not searched, because its annotation database was made by a newer version of "
                + "Lungfish: name of b. Update Lungfish and open the bundle again."
        )
        XCTAssertEqual(
            AnnotationDatabase.LeftOutWords.summary([newer, older], notIn: "file"),
            "1 annotation track is not in this file, because its annotation database is missing or cannot be read: "
                + "name of c. Reopen the bundle, and if this repeats, import those annotations again. "
                + "1 annotation track is not in this file, because its annotation database was made by a newer version of "
                + "Lungfish: name of b. Update Lungfish and open the bundle again. Then export again."
        )
    }

    /// The convert command hands its left-out tracks to the app as JSON, so a track keeps its reason through it, and the
    /// JSON of a track with no reason, which older runs wrote, still reads.
    func testTheReasonSurvivesTheJSONTheAppReadsAndOlderJSONStillDecodes() throws {
        let tracks = AnnotationDatabase.openTracks(try listedTracks())

        let decoded = try JSONDecoder().decode([AnnotationDatabase.LeftOutTrack].self, from: JSONEncoder().encode(tracks.leftOut))

        XCTAssertEqual(
            AnnotationDatabase.LeftOutWords.summary(decoded, notIn: "file"),
            AnnotationDatabase.LeftOutWords.summary(tracks.leftOut, notIn: "file")
        )
        XCTAssertTrue(
            AnnotationDatabase.LeftOutWords.summary(decoded, notIn: "file")?.contains("newer version of Lungfish") == true
        )
        let older = try JSONDecoder().decode(
            [AnnotationDatabase.LeftOutTrack].self, from: Data(#"[{"id":"track-c","name":"two-parent c"}]"#.utf8)
        )
        XCTAssertEqual(older, [AnnotationDatabase.LeftOutTrack(id: "track-c", name: "two-parent c")])
    }
}
