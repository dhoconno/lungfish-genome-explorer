// ClassifierExtractionErrorRebuildWordsTests.swift - The rebuild a TaxTriage refusal advises, and the digits of two refusals
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane W3-1. For a database built before 2026.11.6 the Extract refusal and the notice of the TaxTriage view,
// the Inspector and BLAST Verify end with the `build-db taxtriage --force` command that builds the database anew. Its
// default run removes intermediate files and records no step for them (TAXTRIAGE-REBUILD-CLEANUP-UNRECORDED), and a sample
// whose own BAM the rebuild no longer fits meets a second refusal (TAXTRIAGE-REBUILD-SECOND-REFUSAL). Two other refusals
// wrote their read counts with no digit grouping (READID-MEM-REFUSAL-DIGITS).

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

    // MARK: - TAXTRIAGE-REBUILD-SECOND-REFUSAL

    /// The sentence before the command. The rebuild gives a file only to the sample whose name it starts with, then a dot,
    /// underscore or hyphen, so a sample whose own BAM holds its name in another case or in the middle has no BAM after it.
    private static let rename = "If sample 'S1' has its own BAM in the minimap2 folder under a name that holds 'S1' in "
        + "another case or in the middle, first rename that file to begin with 'S1' and then a dot, underscore or hyphen."

    /// Both words say to rename such a file before they name the command, so the person does not meet a second refusal,
    /// `bamNotFound`, after following the first one. Red before the fix, whose words go from the first sentence to the command.
    func testTheWordsSayToRenameABAMTheRebuildNoLongerFitsBeforeTheCommand() {
        let opening = "This result's database was built by a version of Lungfish before 2026.11.6, so the BAM it records for "
            + "sample 'S1', S1_2.bam, may be another sample's."
        let command = "`lungfish-cli build-db taxtriage \"/Volumes/Lab/TaxTriage run 7\" --force --no-cleanup`"
        XCTAssertEqual(
            Self.refusal, opening + " No reads were extracted. " + Self.rename + " Run \(command), then extract again."
        )
        XCTAssertEqual(Self.notice, opening + " " + Self.rename + " Run \(command), then open the result again.")
    }

    // MARK: - READID-MEM-REFUSAL-DIGITS

    /// The memory refusal and the clipboard cap refusal read their counts with grouped digits, as a person reads them. Red
    /// before the fix, whose words read "Extracting 60000000 reads" and "12345 reads".
    func testTwoRefusalsGroupTheDigitsOfTheirCounts() {
        let memory = ClassifierExtractionError.extractionTooLargeForMemory(
            reads: 60_000_000, taxon: "Homo sapiens", neededBytes: 18_000_000_000, physicalMemoryBytes: 16 << 30
        ).errorDescription ?? ""
        XCTAssertTrue(memory.hasPrefix("Extracting 60,000,000 reads of Homo sapiens needs about "), memory)
        XCTAssertEqual(
            ClassifierExtractionError.clipboardCapExceeded(requested: 12_345, cap: 10_000).errorDescription,
            "Selection contains 12,345 reads, which exceeds the clipboard cap of 10,000. "
                + "Choose Save to File, Save as Bundle, or Share instead."
        )
    }
}
