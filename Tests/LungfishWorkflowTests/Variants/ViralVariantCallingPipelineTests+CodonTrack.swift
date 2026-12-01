// ViralVariantCallingPipelineTests+CodonTrack.swift - iVar reads the first annotation track that holds a CDS
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// IVAR-GFF-EXPORT-GAPS (BIO-c). iVar got the GFF of the bundle's first annotation track whatever it held, so a bundle
// whose first track held primers gave iVar no CDS and its calls no codon or amino-acid change, and an export that
// failed only wrote a log line. iVar now gets the first listed track that holds a CDS, the caller settings name it,
// a note says when another track with CDS was not read, and a failed export ends with the codon-merging-off note.

import XCTest
@testable import LungfishWorkflow
@testable import LungfishCore
@testable import LungfishIO

extension ViralVariantCallingPipelineTests {
    private static func codonTrack(_ id: String, _ name: String) -> AnnotationTrackInfo {
        AnnotationTrackInfo(id: id, name: name, path: "annotations/\(id).db", databasePath: "annotations/\(id).db")
    }

    /// `annotations/<id>.db` of the bundle `makePipeline` made, a database that opens and holds one feature of `type`.
    private func writeCodonTrackDatabase(id: String, type: String) throws {
        let folder = tempDir.appendingPathComponent("test.lungfishref/annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bed = tempDir.appendingPathComponent("\(id).bed")
        try "chr1\t0\t9\t\(id)A\t0\t+\t0\t9\t0\t1\t9,\t0,\t\(type)\n".write(to: bed, atomically: true, encoding: .utf8)
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: folder.appendingPathComponent("\(id).db"))
    }

    private func exportedGFF(_ plan: ViralVariantCallingExecutionPlan) -> String {
        (try? String(contentsOf: plan.workingDirectory.appendingPathComponent("ivar-annotations.gff3"), encoding: .utf8)) ?? ""
    }

    func testIVarReadsTheFirstTrackThatHoldsACDSAndTheCallerSettingsNameIt() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(
            caller: .ivar,
            annotations: [Self.codonTrack("primers", "Primers"), Self.codonTrack("genes", "Genes")],
            toolRunner: toolRunner
        )
        try writeCodonTrackDatabase(id: "primers", type: "primer_binding_site")
        try writeCodonTrackDatabase(id: "genes", type: "CDS")

        let plan = try await pipeline.buildExecutionPlan()
        let result = try await pipeline.run()

        XCTAssertTrue(plan.commandLine.contains(" -g "), plan.commandLine)
        XCTAssertTrue(result.commandLine.contains(" -g "), result.commandLine)
        let gff = exportedGFF(plan)
        XCTAssertTrue(gff.contains("\tCDS\t"), "iVar got the Genes track. \(gff)")
        XCTAssertFalse(gff.contains("primer_binding_site"), "iVar did not get the Primers track. \(gff)")
        XCTAssertTrue(result.callerParametersJSON.contains("\"ivarCodonTrack\":\"Genes\""), result.callerParametersJSON)
        XCTAssertEqual(result.notes, [], "one track holds CDS, so there is nothing to warn about")
    }

    func testIVarGetsNoGFFWhenNoTrackHoldsACDS() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(caller: .ivar, annotations: [Self.codonTrack("primers", "Primers")], toolRunner: toolRunner)
        try writeCodonTrackDatabase(id: "primers", type: "primer_binding_site")

        let plan = try await pipeline.buildExecutionPlan()
        let result = try await pipeline.run()

        XCTAssertFalse(plan.commandLine.contains(" -g "), plan.commandLine)
        XCTAssertFalse(result.commandLine.contains(" -g "), result.commandLine)
        XCTAssertEqual(result.notes, [], "a bundle with no CDS is normal")
        XCTAssertFalse(result.callerParametersJSON.contains("ivarCodonTrack"), result.callerParametersJSON)
    }

    func testIVarRunWithTwoTracksThatHoldCDSSaysItReadOnlyTheFirst() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(
            caller: .ivar,
            annotations: [Self.codonTrack("genes", "Genes"), Self.codonTrack("refseq", "RefSeq genes")],
            toolRunner: toolRunner
        )
        try writeCodonTrackDatabase(id: "genes", type: "CDS")
        try writeCodonTrackDatabase(id: "refseq", type: "CDS")

        let result = try await pipeline.run()

        XCTAssertEqual(result.notes, [
            "Codon and amino-acid changes come from Genes, the bundle's first annotation track with CDS features. "
                + "iVar reads one track, so it did not read RefSeq genes.",
        ])
        XCTAssertTrue(result.callerParametersJSON.contains("\"ivarCodonTrack\":\"Genes\""), result.callerParametersJSON)
    }

    func testIVarRunWhoseCDSTrackExportFailsEndsWithTheCodonMergingOffNote() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(caller: .ivar, annotations: [Self.codonTrack("genes", "Genes")], toolRunner: toolRunner)
        try writeCodonTrackDatabase(id: "genes", type: "CDS")
        // A folder that holds a file where the export writes its GFF, so the export throws.
        let plan = try await pipeline.buildExecutionPlan()
        let blocker = plan.workingDirectory.appendingPathComponent("ivar-annotations.gff3", isDirectory: true)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: blocker.appendingPathComponent("keep"))

        let result = try await pipeline.run()

        XCTAssertFalse(result.commandLine.contains(" -g "), "iVar ran with no GFF. \(result.commandLine)")
        // IVAR-EXPORT-FAIL-WORDS (X5-4 row 2). The database opened, so the note says the write failed and not that the
        // database is missing, and its remedy is not to import the annotations again.
        XCTAssertEqual(
            result.notes,
            [
                "Codon merging was off for this run, because the annotations of Genes could not be written for iVar. "
                    + "So the calls of this run carry no codon or amino-acid change. "
                    + "Check that the disk has free space. Then call variants again.",
            ]
        )
        XCTAssertTrue(
            result.callerParametersJSON.contains("could not be written for iVar"),
            "the caller settings carry the same cause. \(result.callerParametersJSON)"
        )
        XCTAssertFalse(result.callerParametersJSON.contains("missing or cannot be read"), result.callerParametersJSON)
        XCTAssertTrue(result.callerParametersJSON.contains("\"ivarCodonMerging\":\"off\""), result.callerParametersJSON)
        XCTAssertTrue(result.callerParametersJSON.contains("\"left_out_tracks\":[\"Genes\"]"), result.callerParametersJSON)
        XCTAssertFalse(result.callerParametersJSON.contains("ivarCodonTrack"), result.callerParametersJSON)
    }
}
