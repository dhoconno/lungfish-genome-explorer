// GTFPartsNotJoinedCDSFrameTests.swift - A CDS piece of an old track translates in the frame its stored phase gives
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GTF-WORDS-CDS-PIECE-FRAME (S3, backlog-zero X8-7), a probe. The row says the words for one CDS piece, "so this protein
// is only part of it", are not true for a piece that starts out of frame, since it "translates in a wrong frame". The
// import keeps each CDS line's column 8 as `lungfish_gff_phase`, `AnnotationDatabaseRecord.toAnnotation()` puts it on the
// piece's interval, and `TranslationEngine` starts the first codon after that many bases. So a piece of phase 1 or 2 is
// read in frame, and the words are true for it: the protein is the part of the whole that the piece's whole codons give.
// These tests pin that. They pass at the base, so the row has no fault to fix in the words.

import XCTest
@testable import LungfishCore
@testable import LungfishIO

final class GTFPartsNotJoinedCDSFrameTests: XCTestCase {
    /// The translation of one piece as the viewer reads it: a row of the old track made an annotation by the database
    /// record, then translated over the piece's own bases.
    private func translation(phase: String?, bases: String, strand: String = "+") throws -> TranslationResult {
        let attributes = phase.map { "ID=cds1;Name=geneA;lungfish_gff_phase=\($0)" } ?? "ID=cds1;Name=geneA"
        let piece = AnnotationDatabaseRecord(
            name: "geneA", type: "CDS", chromosome: "chr1", start: 0, end: bases.count, strand: strand, attributes: attributes
        ).toAnnotation()
        return try XCTUnwrap(
            TranslationEngine.translateCDS(annotation: piece, sequenceProvider: { start, end in
                String(bases.dropFirst(start).prefix(end - start))
            })
        )
    }

    /// The first one or two bases of a piece of phase 1 or 2 end a codon that began in the piece before it, and the last two
    /// bases begin one that ends in the piece after it. The translation skips the first and drops the last, so what is
    /// left is in frame: ATG AAA TTT is MKF, where frame 0 would give CAT GAA ATT TGG, HEIW.
    func testAPieceOfPhaseOneOrTwoTranslatesInTheFrameItsPhaseGives() throws {
        let one = try translation(phase: "1", bases: "CATGAAATTTGG")
        XCTAssertEqual(one.protein, "MKF")
        XCTAssertEqual(one.phaseOffset, 1)
        let two = try translation(phase: "2", bases: "CCATGAAATTTGG")
        XCTAssertEqual(two.protein, "MKF")
        XCTAssertEqual(two.phaseOffset, 2)
    }

    /// A piece of phase 0, and a piece of a database that kept no phase, translate from their first base.
    func testAPieceOfPhaseZeroOrWithNoStoredPhaseTranslatesFromItsFirstBase() throws {
        for phase in ["0", nil] {
            let result = try translation(phase: phase, bases: "ATGAAATTTGG")
            XCTAssertEqual(result.protein, "MKF", "phase \(phase ?? "none")")
            XCTAssertEqual(result.phaseOffset, 0, "phase \(phase ?? "none")")
        }
    }

    /// A reverse-strand piece. Its coding bases CATGAAATTTGG read from the high end, so the plus strand holds their reverse complement.
    func testAReverseStrandPieceOfPhaseOneTranslatesInTheFrameItsPhaseGives() throws {
        let result = try translation(phase: "1", bases: "CCAAATTTCATG", strand: "-")
        XCTAssertEqual(result.protein, "MKF")
        XCTAssertEqual(result.phaseOffset, 1)
    }
}
