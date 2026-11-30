// BarcodeDetectionFailureWordsTests.swift - Detect barcodes says that no search ran when the kit gave it nothing to search for
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Phase 3.2 lane ALERTS (W-18, ruling WALK-UX item 11). Detect on the default kit, TruSeq Single Index Set A, raised
// "The barcode search stopped before it finished" and told the person to check that the FASTQ file is complete, while
// the details said that no barcode sequence could be built and that nothing ran. The file was sound. The scout raises
// those two errors from its adapter check before any search tool starts, so the body now says no search ran and gives
// the kit's cause and what to try. A search tool that did start and failed keeps the older words
// (RemainingSiteFailureReportsTests).

import XCTest
import LungfishIO
import LungfishKit
import LungfishWorkflow
@testable import LungfishApp

final class BarcodeDetectionFailureWordsTests: XCTestCase {
    private func defaultKitName() throws -> String {
        try XCTUnwrap(BarcodeKitRegistry.kit(byID: "truseq-single-a")).displayName
    }

    func testAKitWithNoSearchSequencesSaysNoSearchRanAndNamesTheKit() throws {
        let kit = try defaultKitName()
        let report = ViewerFailureReports.detectBarcodes(DemultiplexError.emptyAdapterSequences(kitName: kit))

        XCTAssertFalse(report.whatHappened.contains("stopped"), "nothing ran, so nothing stopped: \(report.whatHappened)")
        XCTAssertTrue(report.whatHappened.contains(kit), "the body names the kit: \(report.whatHappened)")
        XCTAssertTrue(report.whatHappened.contains("No search was run"), "the body says nothing ran: \(report.whatHappened)")
        XCTAssertFalse(report.nextStep.contains("FASTQ file is complete"), "the file is not the cause: \(report.nextStep)")
        XCTAssertTrue(report.nextStep.contains("If you used a different kit"), "the next step covers a wrong kit: \(report.nextStep)")
        XCTAssertTrue(report.nextStep.contains("Custom Definition"), "the next step offers the way out: \(report.nextStep)")
        XCTAssertTrue(
            report.details?.contains("No barcode sequences could be built") ?? false,
            "the tool's own text stays in the details: \(String(describing: report.details))"
        )
    }

    func testAKitWhoseBarcodesShareASearchSequenceSaysNoSearchRanToo() throws {
        let kit = try defaultKitName()
        let report = ViewerFailureReports.detectBarcodes(DemultiplexError.ambiguousAdapterSequences(kitName: kit))

        XCTAssertFalse(report.whatHappened.contains("stopped"), "nothing ran, so nothing stopped: \(report.whatHappened)")
        XCTAssertTrue(report.whatHappened.contains(kit), "the body names the kit: \(report.whatHappened)")
        XCTAssertTrue(report.whatHappened.contains("No search was run"), "the body says nothing ran: \(report.whatHappened)")
        XCTAssertTrue(report.whatHappened.contains("same search sequence"), "the body gives the cause: \(report.whatHappened)")
        XCTAssertFalse(report.nextStep.contains("FASTQ file is complete"), "the file is not the cause: \(report.nextStep)")
        XCTAssertTrue(report.nextStep.contains("Custom Definition"), "the next step offers the way out: \(report.nextStep)")
    }

    func testASearchToolThatStartedAndFailedStillSaysTheSearchStopped() {
        let error = DemultiplexError.cutadaptFailed(exitCode: 1, stderr: "cutadapt: error: bad adapter")
        let report = ViewerFailureReports.detectBarcodes(error)

        XCTAssertTrue(report.whatHappened.contains("stopped before it finished"), "a search that ran can stop: \(report.whatHappened)")
        XCTAssertTrue(report.nextStep.contains("FASTQ file is complete"), "the file is a fair thing to check then: \(report.nextStep)")
    }

    // Trust session FIX-IDT review BIO, fix 1 (S3). FIX-IDT's scout refuses the IDT UD kit with `kitSequencesUnderCheck`
    // (a plan file that holds the table's pairs, with `definitionHoldsKitSequencesUnderCheck`) before any search tool
    // starts. The alert worded both as a file problem ("stopped before it finished", "check that the FASTQ file is
    // complete") although the file is sound and a retry fails the same way.
    func testTheIDTKitRefusalSaysNoSearchRanAndOffersACustomDefinitionNotAFileCheck() throws {
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "idt-ud-indexes")).displayName
        for error in [
            DemultiplexError.kitSequencesUnderCheck(kitName: kit),
            DemultiplexError.definitionHoldsKitSequencesUnderCheck(kitName: kit),
        ] {
            let report = ViewerFailureReports.detectBarcodes(error)
            XCTAssertFalse(report.whatHappened.contains("stopped"), "nothing ran, so nothing stopped: \(report.whatHappened)")
            XCTAssertTrue(report.whatHappened.contains(kit), "the body names the kit: \(report.whatHappened)")
            XCTAssertTrue(report.whatHappened.contains("No search was run"), "the body says nothing ran: \(report.whatHappened)")
            XCTAssertFalse(report.nextStep.contains("FASTQ file is complete"), "the file is not the cause: \(report.nextStep)")
            // A definition that holds the kit's pairs is sent to its own "# kit:" line instead (W10-1 review SF1, below).
            if case .kitSequencesUnderCheck = error {
                XCTAssertTrue(report.nextStep.contains("Custom Definition"), "the next step offers the way out: \(report.nextStep)")
            }
        }
    }

    // W10-1 review SF1 (S3, UX). W10-1 took the IDT UD kit out of every kit list for good, and it returns only as a new
    // row, so "are being checked and Lungfish does not use them for now" promised a check that no longer comes. Detect
    // now says the sequences were never checked against Illumina's index sheet, and a definition that holds the kit's
    // pairs is told to delete its "# kit:" line and type the sheet's i7 and i5 sequences (`requireVerifiedKitSequences`).
    func testIDTRefusalsOnDetectPromiseNoCheckAndNameTheKitLine() throws {
        let kit = "IDT for Illumina UD Indexes (96 pairs)"
        let kitReport = ViewerFailureReports.detectBarcodes(DemultiplexError.kitSequencesUnderCheck(kitName: kit))
        let definitionReport = ViewerFailureReports.detectBarcodes(DemultiplexError.definitionHoldsKitSequencesUnderCheck(kitName: kit))
        for report in [kitReport, definitionReport] {
            XCTAssertFalse(report.whatHappened.contains("being checked"), "no check is coming: \(report.whatHappened)")
            XCTAssertTrue(
                report.whatHappened.contains("never checked against Illumina's index sheet"),
                "the body says why the kit is not used: \(report.whatHappened)"
            )
        }
        XCTAssertTrue(
            definitionReport.nextStep.contains("Delete the definition's \"# kit:\" line"),
            "a definition is told which line to delete: \(definitionReport.nextStep)"
        )
    }

    // Backlog zero lane W2-8, DEMUX-DETECT-FAILURE-WORDS (S3). Every other `DemultiplexError` took the catch-all words,
    // "Check that the FASTQ file is complete", and so did a FASTQ file outside a project, which the scout refuses with
    // `ProjectTempError` before any search tool starts. The file is sound in each case, so a check of it changes nothing.
    private func assertNoFileCheckIsAdvised(
        _ report: FailureReport, kit: String? = nil, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertFalse(report.nextStep.contains("complete"), "the file is not the cause: \(report.nextStep)", file: file, line: line)
        XCTAssertFalse(report.whatHappened.contains("stopped"), "nothing stopped: \(report.whatHappened)", file: file, line: line)
        XCTAssertTrue(report.whatHappened.contains("no barcodes were detected"), report.whatHappened, file: file, line: line)
        if let kit {
            XCTAssertTrue(report.whatHappened.contains("\"\(kit)\""), "the body names the kit: \(report.whatHappened)", file: file, line: line)
        }
    }

    func testAKitWhoseBarcodesNoneStoodAboveChanceNamesTheKitAndOffersTheKitWayOut() {
        let report = ViewerFailureReports.detectBarcodes(DemultiplexError.noBarcodeAboveChance(kitName: "K"))
        assertNoFileCheckIsAdvised(report, kit: "K")
        XCTAssertTrue(report.whatHappened.contains("chance"), report.whatHappened)
        XCTAssertTrue(report.nextStep.contains("If you used a different kit"), report.nextStep)
        XCTAssertTrue(report.nextStep.contains("Custom Definition"), report.nextStep)
    }

    func testAKitTheChanceCheckCannotJudgeSaysDetectCannotTellItsReadsApartAndSendsThePersonToTheRun() {
        for error in [
            DemultiplexError.chanceCheckCannotJudgeKit(kitName: "K"),
            DemultiplexError.chanceCheckCannotJudgeKitSearchedAnywhere(kitName: "K"),
            DemultiplexError.chanceCheckCannotJudgeKitPairsSearchedAnywhere(kitName: "K"),
        ] {
            let report = ViewerFailureReports.detectBarcodes(error)
            assertNoFileCheckIsAdvised(report, kit: "K")
            XCTAssertTrue(report.whatHappened.contains("by chance"), report.whatHappened)
            XCTAssertTrue(report.nextStep.contains("Run Demultiplex Barcodes from the FASTQ operations dialog"), report.nextStep)
            XCTAssertTrue(report.nextStep.contains("Show Details has the full message"), report.nextStep)
        }
    }

    func testDetectOnAFastqFileOutsideAProjectSaysThatAndOffersAnImport() {
        let error = ProjectTempError.projectContextRequired(contextURL: URL(fileURLWithPath: "/tmp/reads.fastq"))
        let report = ViewerFailureReports.detectBarcodes(error)
        assertNoFileCheckIsAdvised(report)
        XCTAssertTrue(report.whatHappened.contains("is in a project"), report.whatHappened)
        XCTAssertTrue(report.nextStep.hasPrefix("Import the FASTQ file into a project"), report.nextStep)
    }

    /// W2-8-UX SF1. "found no barcode ... on more reads than chance" read as "found no barcode on more reads", and with no
    /// comma "reads that carry one and no barcodes were detected" read as one phrase. The words are the run's own sentence
    /// for the same error (`DemultiplexError.noBarcodeAboveChance`) and a clause set off by its comma.
    func testTheFloorSentencesOfDetectReadOneWay() {
        let aboveChance = ViewerFailureReports.detectBarcodes(DemultiplexError.noBarcodeAboveChance(kitName: "K"))
        XCTAssertTrue(
            aboveChance.whatHappened.contains("No barcode of the kit \"K\" matched more reads than chance alone gives"),
            aboveChance.whatHappened
        )
        let cannotJudge = ViewerFailureReports.detectBarcodes(DemultiplexError.chanceCheckCannotJudgeKit(kitName: "K"))
        XCTAssertTrue(
            cannotJudge.whatHappened.contains("from reads that carry one, and no barcodes were detected"),
            cannotJudge.whatHappened
        )
    }
}
