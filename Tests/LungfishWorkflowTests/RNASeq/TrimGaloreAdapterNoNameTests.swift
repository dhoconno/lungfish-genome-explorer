// TrimGaloreAdapterNoNameTests.swift - A console line that holds no adapter name no longer traps the reader (backlog zero,
// lane W1-7, row TRIMGALORE-REPORT-NO-NAME-TRAPS)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishCore
@testable import LungfishWorkflow

final class TrimGaloreAdapterNoNameTests: XCTestCase {
    static let noNameLine = "Using adapter for trimming (count: 3)"

    /// The match " adapter for trimming (count: " of this line starts at offset 5, inside the "Using " prefix, so the name
    /// range 6..<5 trapped. The line reads as a detection line that names no adapter, and a line whose name is empty
    /// (the match at offset 6) reads the same way.
    func testAConsoleLineThatNamesNoAdapterReadsAsADetectionWithNoName() {
        XCTAssertEqual(
            TrimGaloreAdapterReport.detection(in: Self.noNameLine), .detected(line: Self.noNameLine, name: ""))
        let empty = "Using  adapter for trimming (count: 3)"
        XCTAssertEqual(TrimGaloreAdapterReport.detection(in: empty), .detected(line: empty, name: ""))
    }

    /// The adopt reads the call's reports with the console, so the whole reader returns, says nothing of an adapter that
    /// the line did not name, and keeps the line as written.
    func testTheCallsSentenceForANoNameLineDoesNotSayAutoDetected() throws {
        let report = TrimGaloreAdapterReport.read(
            reports: [try TrimGaloreAdapterReportTests.illuminaReport()], console: Self.noNameLine + "\n")
        XCTAssertFalse(report.sentence.contains("auto-detected"), report.sentence)
        XCTAssertEqual(report.lines["adapterDetection"], .string(Self.noNameLine))
    }
}
