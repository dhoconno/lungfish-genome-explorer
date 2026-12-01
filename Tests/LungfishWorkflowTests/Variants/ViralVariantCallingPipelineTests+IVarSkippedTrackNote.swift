// ViralVariantCallingPipelineTests+IVarSkippedTrackNote.swift - iVar names an earlier track it could not read
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// IVAR-UNREADABLE-TRACK-SKIPPED-SILENT (X5-4 row 3). iVar reads the first listed track that holds a CDS. A track listed
// before it whose database is missing, cannot be read or was made by a newer Lungfish was skipped with no word, though
// it may be the track the person expects the codon changes to come from. The run's notes now name each such track.

import XCTest
@testable import LungfishWorkflow
@testable import LungfishCore
@testable import LungfishIO

extension ViralVariantCallingPipelineTests {
    func testIVarRunNamesAnEarlierTrackWhoseDatabaseIsMissingWhenALaterTrackHoldsCDS() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(
            caller: .ivar,
            annotations: [Self.ivarNoteTrack("old", "Old Genes"), Self.ivarNoteTrack("genes", "Genes")],
            toolRunner: toolRunner
        )
        try writeIVarNoteDatabase(id: "genes")

        let result = try await pipeline.run()

        XCTAssertTrue(result.commandLine.contains(" -g "), "iVar read the later track. \(result.commandLine)")
        XCTAssertEqual(
            result.notes,
            [
                "Old Genes is listed before Genes, the track the codon and amino-acid changes come from, but its "
                    + "annotation database is missing or cannot be read, so iVar could not check it for CDS features. "
                    + "Reopen the bundle, and if this repeats, import those annotations again. Then call variants again.",
            ]
        )
        XCTAssertTrue(result.callerParametersJSON.contains("\"ivarCodonTrack\":\"Genes\""), result.callerParametersJSON)
        XCTAssertFalse(result.callerParametersJSON.contains("\"ivarCodonMerging\":\"off\""), "merging was on")
    }

    func testIVarRunNamesAnEarlierTrackAMoreRecentLungfishMadeAndSaysToUpdate() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(
            caller: .ivar,
            annotations: [Self.ivarNoteTrack("new", "New Genes"), Self.ivarNoteTrack("genes", "Genes")],
            toolRunner: toolRunner
        )
        try writeIVarNoteDatabase(id: "new", schemaVersion: 99)
        try writeIVarNoteDatabase(id: "genes")

        let result = try await pipeline.run()

        XCTAssertEqual(
            result.notes,
            [
                "New Genes is listed before Genes, the track the codon and amino-acid changes come from, but its "
                    + "annotation database was made by a newer version of Lungfish, so iVar could not check it for CDS "
                    + "features. Update Lungfish and open the bundle again. Then call variants again.",
            ]
        )
    }

    func testIVarRunNamesSeveralEarlierTracksTogether() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(
            caller: .ivar,
            annotations: [
                Self.ivarNoteTrack("a", "Old A"), Self.ivarNoteTrack("b", "Old B"), Self.ivarNoteTrack("genes", "Genes"),
            ],
            toolRunner: toolRunner
        )
        try writeIVarNoteDatabase(id: "genes")

        let result = try await pipeline.run()

        XCTAssertEqual(
            result.notes,
            [
                "Old A, Old B are listed before Genes, the track the codon and amino-acid changes come from, but their "
                    + "annotation databases are missing or cannot be read, so iVar could not check them for CDS features. "
                    + "Reopen the bundle, and if this repeats, import those annotations again. Then call variants again.",
            ]
        )
    }

    /// A track listed after the one iVar read changes nothing, since iVar reads the first listed track that holds a CDS
    /// whether or not a later one opens, so it gets no note.
    func testIVarRunSaysNothingOfALaterTrackThatCannotBeRead() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(
            caller: .ivar,
            annotations: [Self.ivarNoteTrack("genes", "Genes"), Self.ivarNoteTrack("later", "Later Genes")],
            toolRunner: toolRunner
        )
        try writeIVarNoteDatabase(id: "genes")

        let result = try await pipeline.run()

        XCTAssertEqual(result.notes, [])
        XCTAssertTrue(result.callerParametersJSON.contains("\"ivarCodonTrack\":\"Genes\""), result.callerParametersJSON)
    }
}
