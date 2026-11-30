// FASTQDrawerSheetReasonStopTests.swift - The FASTQ drawer's not-saved sheet puts a full stop after a reason that has none
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W14-3 of backlog-zero 2026-11-29, row FASTQ-DRAWER-SHEET-REASON-NO-PERIOD (S4, UX). The sheet on leaving the
// dataset and the one on closing the window wrote the system's reason and then "The settings saved earlier are
// unchanged." So a reason with no full stop ran into it, as in "No space The settings saved earlier". The Quit sheet
// ends each reason with a full stop (`FASTQDrawerEditQuitConfirmation.advice(for:)`), and these two sheets do the same.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class FASTQDrawerSheetReasonStopTests: XCTestCase {
    private func edit(reason: String) -> UnkeptFASTQDrawerEdit {
        UnkeptFASTQDrawerEdit(
            datasetURL: URL(fileURLWithPath: "/nonexistent/W14-3/reads.fastq"), reason: reason, window: nil
        )
    }

    private func assertStarts(_ text: String, with expected: String, _ sheet: String, line: UInt = #line) {
        XCTAssertEqual(String(text.prefix(expected.count)), expected, "\(sheet) reads: \(text)", line: line)
    }

    func testAReasonWithNoFullStopGetsOneBeforeTheSettingsSentence() {
        let noSpace = edit(reason: "No space")
        assertStarts(
            ViewerViewController.unkeptFASTQDrawerEditAlert(noSpace).informativeText,
            with: "No space. The settings saved earlier are unchanged.", "the sheet on leaving"
        )
        assertStarts(
            ViewerViewController.unkeptFASTQDrawerEditAlert(noSpace, closingWindow: true).informativeText,
            with: "No space. The settings saved earlier are unchanged. The window closes when you press OK.",
            "the sheet on closing"
        )
    }

    /// Control: a reason that has its full stop gets no second one, as in the Quit sheet.
    func testAReasonThatEndsWithAFullStopKeepsOneAndOnlyOne() {
        let written = edit(reason: "The folder cannot be written.")
        for (sheet, text) in [
            ("the sheet on leaving", ViewerViewController.unkeptFASTQDrawerEditAlert(written).informativeText),
            ("the sheet on closing", ViewerViewController.unkeptFASTQDrawerEditAlert(written, closingWindow: true).informativeText),
        ] {
            assertStarts(text, with: "The folder cannot be written. The settings saved earlier are unchanged.", sheet)
            XCTAssertFalse(text.contains(".."), "\(sheet) doubled a full stop: \(text)")
        }
    }
}
