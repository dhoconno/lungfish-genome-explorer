// ViralVariantCallingPipelineTests+LeftOutTrack.swift - iVar says when codon merging was off, and why
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOT-EXPORT-MISSING-TRACK (BIO-EXPORT-MISSING-TRACK-17 row 5). iVar merges codons from the GFF of the bundle's
// first annotation track. When that track's database was missing the pipeline logged an error and ran iVar with no
// GFF, so the calls carried no codon or amino-acid change and nothing the person reads said so. The run's result
// now says that codon merging was off and names the track, and its caller settings record `left_out_tracks`.

import XCTest
@testable import LungfishWorkflow
@testable import LungfishCore
@testable import LungfishIO

extension ViralVariantCallingPipelineTests {
    func testIVarRunWhoseFirstTracksDatabaseIsMissingSaysCodonMergingWasOffAndNamesTheTrack() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(
            caller: .ivar,
            annotations: [
                AnnotationTrackInfo(id: "genes", name: "Genes", path: "annotations/genes.db", databasePath: "annotations/genes.db"),
            ],
            toolRunner: toolRunner
        )

        let result = try await pipeline.run()

        XCTAssertFalse(result.commandLine.contains("ivar-annotations.gff3"), "iVar ran with no GFF. \(result.commandLine)")
        XCTAssertTrue(
            result.callerParametersJSON.contains("\"left_out_tracks\":[\"Genes\"]"),
            "the caller settings name the track left out. \(result.callerParametersJSON)"
        )
        XCTAssertTrue(
            result.callerParametersJSON.contains("\"ivarCodonMerging\":\"off\""),
            "the caller settings say codon merging was off. \(result.callerParametersJSON)"
        )
        let said = String(describing: result)
        XCTAssertTrue(said.contains("Codon merging was off"), "the run's result says codon merging was off. \(said)")
        XCTAssertTrue(said.contains("Genes"), "the run's result names the track. \(said)")
    }

    // MARK: - The plan line (IVAR-PLAN-LINE-SAYS-GFF)

    // The plan's command line is what the app shows before the run. It named `-g ivar-annotations.gff3` for a bundle
    // whose first track's database is missing or cannot be read, and the run then passed no GFF and said codon merging
    // was off. The plan line now follows the run's test, so it shows `-g` only when the first track's database opens.

    private static let genesTrack = AnnotationTrackInfo(
        id: "genes", name: "Genes", path: "annotations/genes.db", databasePath: "annotations/genes.db"
    )

    /// `annotations/genes.db` of the bundle `makePipeline` made, a real database that opens and holds a CDS, since iVar
    /// reads the first track that holds one (IVAR-GFF-EXPORT-GAPS).
    func writeOpenableGenesDatabase() throws {
        let folder = tempDir.appendingPathComponent("test.lungfishref/annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let bed = tempDir.appendingPathComponent("genes.bed")
        try "chr1\t0\t9\tgeneA\t0\t+\t0\t9\t0\t1\t9,\t0,\tCDS\n".write(to: bed, atomically: true, encoding: .utf8)
        _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: folder.appendingPathComponent("genes.db"))
    }

    func testIVarPlanLineHasNoGFFWhenTheFirstTracksDatabaseIsMissing() async throws {
        let pipeline = try makePipeline(caller: .ivar, annotations: [Self.genesTrack])

        let plan = try await pipeline.buildExecutionPlan()

        XCTAssertFalse(plan.commandLine.contains("ivar-annotations.gff3"), "the run passes no GFF. \(plan.commandLine)")
        XCTAssertFalse(plan.commandLine.contains(" -g "), plan.commandLine)
    }

    func testIVarPlanLineHasNoGFFWhenTheFirstTracksDatabaseCannotBeRead() async throws {
        let pipeline = try makePipeline(caller: .ivar, annotations: [Self.genesTrack])
        let folder = tempDir.appendingPathComponent("test.lungfishref/annotations", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not a database".utf8).write(to: folder.appendingPathComponent("genes.db"))

        let plan = try await pipeline.buildExecutionPlan()

        XCTAssertFalse(plan.commandLine.contains("ivar-annotations.gff3"), "the run passes no GFF. \(plan.commandLine)")
    }

    func testIVarPlanLineKeepsTheGFFWhenTheFirstTracksDatabaseOpens() async throws {
        let pipeline = try makePipeline(caller: .ivar, annotations: [Self.genesTrack])
        try writeOpenableGenesDatabase()

        let plan = try await pipeline.buildExecutionPlan()

        let gff = plan.workingDirectory.appendingPathComponent("ivar-annotations.gff3").path
        XCTAssertTrue(plan.commandLine.contains("-g \(gff)"), plan.commandLine)
    }

    /// IVAR-PLAN-LINE-SAYS-GFF. The plan line and the line the run records agree on `-g` for the bundle `prepare` leaves.
    /// The plan and the run both read `ivarCodonTrackChoice()` (IVAR-GFF-EXPORT-GAPS), so a later change to the plan's
    /// test or the run's alone turns these three tests red (W6-2 review, SF1).
    private func assertPlanLineAndRunAgreeOnTheGFF(
        expectGFF: Bool, prepare: () throws -> Void, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(caller: .ivar, annotations: [Self.genesTrack], toolRunner: toolRunner)
        try prepare()
        let plan = try await pipeline.buildExecutionPlan()
        let result = try await pipeline.run()
        XCTAssertEqual(plan.commandLine.contains(" -g "), expectGFF, "plan: \(plan.commandLine)", file: file, line: line)
        XCTAssertEqual(result.commandLine.contains(" -g "), expectGFF, "run: \(result.commandLine)", file: file, line: line)
    }

    func testIVarPlanLineAndRunAgreeOnNoGFFWhenTheFirstTracksDatabaseIsMissing() async throws {
        try await assertPlanLineAndRunAgreeOnTheGFF(expectGFF: false, prepare: {})
    }

    func testIVarPlanLineAndRunAgreeOnNoGFFWhenTheFirstTracksDatabaseCannotBeRead() async throws {
        try await assertPlanLineAndRunAgreeOnTheGFF(expectGFF: false, prepare: {
            let folder = self.tempDir.appendingPathComponent("test.lungfishref/annotations", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("not a database".utf8).write(to: folder.appendingPathComponent("genes.db"))
        })
    }

    func testIVarPlanLineAndRunAgreeOnTheGFFWhenTheFirstTracksDatabaseOpens() async throws {
        try await assertPlanLineAndRunAgreeOnTheGFF(expectGFF: true, prepare: { try self.writeOpenableGenesDatabase() })
    }

    func testIVarRunOfABundleWithNoAnnotationTrackRecordsNoLeftOutTrack() async throws {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(caller: .ivar, toolRunner: toolRunner)

        let result = try await pipeline.run()

        XCTAssertFalse(result.callerParametersJSON.contains("left_out_tracks"), result.callerParametersJSON)
        XCTAssertFalse(String(describing: result).contains("Codon merging was off"), "an unannotated bundle is normal")
    }
}
