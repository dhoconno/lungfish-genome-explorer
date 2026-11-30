// ClassifierExtractionErrorRebuildWordsTests.swift - The rebuild a TaxTriage refusal advises, and the digits of two refusals
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3-1. For a database built before 2026.11.6 the Extract refusal and the notice of the TaxTriage view,
// the Inspector and BLAST Verify end with the `build-db taxtriage --force` command that builds the database anew. Its
// default run removes intermediate files and records no step for them (TAXTRIAGE-REBUILD-CLEANUP-UNRECORDED).

import XCTest
@testable import LungfishWorkflow

final class ClassifierExtractionErrorRebuildWordsTests: XCTestCase {

    /// A result folder whose path holds a space, as a person's folders often do.
    private static let folder = URL(fileURLWithPath: "/Volumes/Lab/TaxTriage run 7", isDirectory: true)

    /// The Extract refusal for sample S1, whose recorded BAM `S1_2.bam` an older build may have fitted.
    private static var refusal: String {
        ClassifierExtractionError.taxTriageBAMBeforeFitMark(sampleId: "S1", fileName: "S1_2.bam", resultFolder: folder)
            .errorDescription ?? ""
    }

    /// The notice the TaxTriage view, the Inspector and BLAST Verify show for the same sample.
    private static var notice: String {
        ClassifierExtractionError.taxTriageBAMBeforeFitMarkNotice(sampleId: "S1", fileName: "S1_2.bam", resultFolder: folder)
    }

    // MARK: - TAXTRIAGE-REBUILD-CLEANUP-UNRECORDED

    /// The advised rebuild runs with `--no-cleanup`, so it removes no file that no step of its record names. Red at the
    /// base, whose command ends at `--force`.
    func testTheAdvisedRebuildRunsWithNoCleanup() {
        let command = "`lungfish-cli build-db taxtriage \"/Volumes/Lab/TaxTriage run 7\" --force --no-cleanup`"
        XCTAssertTrue(Self.refusal.contains("Run \(command), then extract again."), Self.refusal)
        XCTAssertTrue(Self.notice.contains("Run \(command), then open the result again."), Self.notice)
    }
}
