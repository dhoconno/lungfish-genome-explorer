// FASTQDrawerSheetApostropheTests.swift - The FASTQ drawer's two not-saved sheets write drawer's with a straight apostrophe
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W11-6 of backlog-zero 2026-11-29, row FASTQ-DRAWER-QUIT-SHEET-APOSTROPHE-MIX (ruling UX-a). Every other alert
// message and button title in LungfishApp writes its apostrophes straight (U+0027), as the genotype Quit sheet's
// "Don't Quit" beside it does.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class FASTQDrawerSheetApostropheTests: XCTestCase {
    func testBothDrawerSheetsWriteDrawersWithAStraightApostrophe() {
        let edit = UnkeptFASTQDrawerEdit(
            datasetURL: URL(fileURLWithPath: "/nonexistent/W11-6/reads.fastq"),
            reason: "The folder cannot be written.",
            window: nil
        )
        let messages = [
            ("the Quit sheet", FASTQDrawerEditQuitConfirmation.message(for: [edit])),
            ("the sheet on leaving or closing", ViewerViewController.unkeptFASTQDrawerEditAlert(edit).messageText),
            ("the close sheet", ViewerViewController.unkeptFASTQDrawerEditAlert(edit, closingWindow: true).messageText),
        ]
        for (sheet, message) in messages {
            XCTAssertTrue(message.contains("drawer\u{27}s"), "\(sheet) does not write drawer's with U+0027: \(message)")
            XCTAssertFalse(message.contains("\u{2019}"), "\(sheet) still has a curly apostrophe: \(message)")
        }
    }
}
