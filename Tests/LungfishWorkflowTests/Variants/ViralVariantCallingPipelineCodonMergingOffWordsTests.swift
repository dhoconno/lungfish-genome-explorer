// ViralVariantCallingPipelineCodonMergingOffWordsTests.swift - The words of the note that says iVar's codon merging was off
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// ANNOT-EXPORT-3 (BIO and UX review of ANNOT-EXPORT, SF-3). The note put the effect before the cause and ended on a
// remedy that cannot recreate a missing file, so the person was not told to make the calls again. It now gives the
// cause, then the effect, then the remedy, and says to call variants again.

import XCTest
import LungfishIO
@testable import LungfishWorkflow

final class ViralVariantCallingPipelineCodonMergingOffWordsTests: XCTestCase {
    func testTheNoteGivesTheCauseBeforeTheEffectAndTellsThePersonToCallVariantsAgain() {
        let note = ViralVariantCallingPipeline.codonMergingOffNote(AnnotationDatabase.LeftOutTrack(id: "track-g", name: "Genes"))

        XCTAssertEqual(
            note,
            "Codon merging was off for this run, because the annotation database of Genes is missing or cannot be read. "
                + "So the calls of this run carry no codon or amino-acid change. "
                + "Reopen the bundle, and if this repeats, import those annotations again. Then call variants again."
        )
    }

    /// CONVERT-IVAR-REFUSE-ESCAPING-DB-PATH. A track whose database path leaves the bundle is said to be outside it, in the
    /// note and in the note for a track listed before the one iVar read. The track comes from JSON, the form a record
    /// keeps, so the test builds at a base whose track has no such field.
    func testATrackOutsideTheBundleIsSaidToBeOutsideIt() throws {
        let json = Data(#"{"id":"track-s","name":"Shared","outsideBundle":true}"#.utf8)
        let track = try JSONDecoder().decode(AnnotationDatabase.LeftOutTrack.self, from: json)
        XCTAssertEqual(
            ViralVariantCallingPipeline.codonMergingOffNote(track),
            "Codon merging was off for this run, because the annotation database of Shared is outside the source bundle. "
                + "So the calls of this run carry no codon or amino-acid change. "
                + "Import those annotations into this bundle again and remove the old track. Then call variants again."
        )
        let skipped = ViralVariantCallingPipeline.codonTracksSkippedNotes(read: "Genes", skipped: [track])
        XCTAssertEqual(skipped.count, 1)
        XCTAssertTrue(skipped.first?.contains("its annotation database is outside the source bundle, so iVar") == true, "\(skipped)")
    }
}
