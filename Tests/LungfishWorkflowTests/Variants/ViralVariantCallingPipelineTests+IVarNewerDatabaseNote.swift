// ViralVariantCallingPipelineTests+IVarNewerDatabaseNote.swift - iVar's note says to update Lungfish for a newer database
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// IVAR-NOTE-NEWER-DB-WORDS (X5-4 row 1). When the first annotation track's database was made by a newer version of
// Lungfish, the codon-merging-off note said that the database is missing or cannot be read and told the person to
// import the annotations again. Importing again cannot help, since only an update reads that database. The left-out
// track carries `madeByNewerVersion`, and the note now says so and gives the update remedy that the drawer, the
// exports and the extraction give (NEWERDB).

import SQLite3
import XCTest
@testable import LungfishWorkflow
@testable import LungfishCore
@testable import LungfishIO

extension ViralVariantCallingPipelineTests {
    /// The manifest entry of annotation track `id`, whose database `writeIVarNoteDatabase` writes.
    static func ivarNoteTrack(_ id: String, _ name: String) -> AnnotationTrackInfo {
        AnnotationTrackInfo(id: id, name: name, path: "annotations/\(id).db", databasePath: "annotations/\(id).db")
    }

    /// `annotations/<id>.db` of the bundle `makePipeline` made, a database that opens and holds one feature of `type`.
    /// A `schemaVersion` turns it into a database a newer version of Lungfish made, which the reader refuses.
    func writeIVarNoteDatabase(id: String, type: String = "CDS", schemaVersion: Int? = nil) throws {
        let folder = tempDir.appendingPathComponent("test.lungfishref/annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bed = tempDir.appendingPathComponent("\(id).bed")
        try "chr1\t0\t9\t\(id)A\t0\t+\t0\t9\t0\t1\t9,\t0,\t\(type)\n".write(to: bed, atomically: true, encoding: .utf8)
        let url = folder.appendingPathComponent("\(id).db")
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: url)
        guard let schemaVersion else { return }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(
            sqlite3_exec(db, "UPDATE db_metadata SET value = '\(schemaVersion)' WHERE key = 'schema_version'", nil, nil, nil),
            SQLITE_OK
        )
    }

    private static let newerDatabaseNote =
        "Codon merging was off for this run, because the annotation database of Genes was made by a newer version of "
        + "Lungfish. So the calls of this run carry no codon or amino-acid change. "
        + "Update Lungfish and open the bundle again. Then call variants again."

    func testIVarRunWhoseFirstTracksDatabaseWasMadeByANewerLungfishSaysToUpdateLungfish() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(
            caller: .ivar, annotations: [Self.ivarNoteTrack("genes", "Genes")], toolRunner: toolRunner
        )
        try writeIVarNoteDatabase(id: "genes", schemaVersion: 99)

        let result = try await pipeline.run()

        XCTAssertFalse(result.commandLine.contains(" -g "), "iVar ran with no GFF. \(result.commandLine)")
        XCTAssertEqual(result.notes, [Self.newerDatabaseNote])
        XCTAssertTrue(
            result.callerParametersJSON.contains("was made by a newer version of Lungfish"),
            "the caller settings carry the same cause. \(result.callerParametersJSON)"
        )
        XCTAssertFalse(
            result.callerParametersJSON.contains("import those annotations again"),
            "importing again cannot read a newer database. \(result.callerParametersJSON)"
        )
        XCTAssertTrue(result.callerParametersJSON.contains("\"left_out_tracks\":[\"Genes\"]"), result.callerParametersJSON)
    }

    func testTheNoteForADatabaseANewerLungfishMadeSaysToUpdateAndNotToImportAgain() {
        let track = AnnotationDatabase.LeftOutTrack(id: "track-g", name: "Genes", madeByNewerVersion: true)

        XCTAssertEqual(ViralVariantCallingPipeline.codonMergingOffNote(track), Self.newerDatabaseNote)
    }
}
