// GeneiousInlineRefusalReportTests.swift - the app's failure report for a Geneious export refused for inline sequences
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import LungfishWorkflow
@testable import LungfishApp

/// GENEIOUS-INLINE-REFUSAL-WRONG-NEXT-STEP. The app runs `lungfish-cli import geneious` and shows what the command
/// said when it refused. An export of only inline sequences is complete, and importing it again fails the same way,
/// so the report must say what to do instead.
@MainActor
final class GeneiousInlineRefusalReportTests: XCTestCase {
    func testTheReportOfAnInlineRefusalSaysToExportGenBankAndNotToImportAgain() {
        let refusal = GeneiousImportScannerError.onlyInlineDocuments(documentKinds: ["com.biomatters.geneious.publicapi.implementations.DefaultAlignmentDocument": 3]).localizedDescription
        let report = AppFailureReports.importGeneiousExport(CLIApplicationExportImportRunner.RunError.failedEvent(refusal))

        XCTAssertFalse(
            report.nextStep.contains("complete Geneious export"),
            "The file is complete and importing it again fails the same way: \(report.nextStep)"
        )
        XCTAssertTrue(report.nextStep.contains("GenBank"), "The step must say what to do: \(report.nextStep)")
        XCTAssertTrue(report.whatHappened.contains("inline"), "The report must say why: \(report.whatHappened)")
    }

    /// The control. A failure that is not a refusal keeps the generic step.
    func testAnyOtherFailureKeepsTheGenericStep() {
        let report = AppFailureReports.importGeneiousExport(rawFailureError())

        XCTAssertTrue(report.nextStep.contains("complete Geneious export"), report.nextStep)
    }
}
