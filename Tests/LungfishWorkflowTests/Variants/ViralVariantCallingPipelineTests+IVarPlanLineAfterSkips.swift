// ViralVariantCallingPipelineTests+IVarPlanLineAfterSkips.swift - The plan line and the run agree when a track is skipped
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// IVAR-PLAN-LINE-SAYS-GFF (X5-4 row 4, a probe). The row said the dry-run line still names `-g ivar-annotations.gff3`
// when the first track's database is missing or unreadable, and the run then says codon merging was off. The line
// follows the run's choice since 4c0e7b9df and 7b2450068 (`ivarCodonTrackChoice()`), so these tests pin the cases the
// older tests leave open, which are a first track that is missing with no CDS elsewhere, a first track that is missing
// with a CDS later, and a first track a newer Lungfish made.

import XCTest
@testable import LungfishWorkflow
@testable import LungfishCore
@testable import LungfishIO

extension ViralVariantCallingPipelineTests {
    /// The plan line and the line the run records, for the bundle `prepare` leaves.
    private func planAndRunLines(
        annotations: [AnnotationTrackInfo], prepare: () throws -> Void
    ) async throws -> (plan: String, run: ViralVariantCallingPipelineResult) {
        let toolRunner = try makeFakeVariantToolRunner()
        let pipeline = try makePipeline(caller: .ivar, annotations: annotations, toolRunner: toolRunner)
        try prepare()
        let plan = try await pipeline.buildExecutionPlan()
        return (plan.commandLine, try await pipeline.run())
    }

    func testPlanLineAndRunNameNoGFFWhenTheFirstTrackIsMissingAndTheOnlyOtherTrackHoldsNoCDS() async throws {
        let (plan, run) = try await planAndRunLines(
            annotations: [Self.ivarNoteTrack("old", "Old Genes"), Self.ivarNoteTrack("primers", "Primers")],
            prepare: { try self.writeIVarNoteDatabase(id: "primers", type: "primer_binding_site") }
        )

        XCTAssertFalse(plan.contains(" -g "), "the run passes no GFF. \(plan)")
        XCTAssertFalse(run.commandLine.contains(" -g "), run.commandLine)
        XCTAssertEqual(run.notes.count, 1, "the run says codon merging was off. \(run.notes)")
        XCTAssertTrue(run.notes.first?.hasPrefix("Codon merging was off for this run") == true, "\(run.notes)")
    }

    func testPlanLineAndRunNameTheGFFWhenTheFirstTrackIsMissingAndALaterTrackHoldsCDS() async throws {
        let (plan, run) = try await planAndRunLines(
            annotations: [Self.ivarNoteTrack("old", "Old Genes"), Self.ivarNoteTrack("genes", "Genes")],
            prepare: { try self.writeIVarNoteDatabase(id: "genes") }
        )

        XCTAssertTrue(plan.contains(" -g "), "the run reads the later track. \(plan)")
        XCTAssertTrue(run.commandLine.contains(" -g "), run.commandLine)
    }

    func testPlanLineNamesNoGFFWhenTheFirstTracksDatabaseWasMadeByANewerLungfish() async throws {
        let (plan, run) = try await planAndRunLines(
            annotations: [Self.ivarNoteTrack("genes", "Genes")],
            prepare: { try self.writeIVarNoteDatabase(id: "genes", schemaVersion: 99) }
        )

        XCTAssertFalse(plan.contains(" -g "), "the run passes no GFF. \(plan)")
        XCTAssertFalse(run.commandLine.contains(" -g "), run.commandLine)
    }
}
