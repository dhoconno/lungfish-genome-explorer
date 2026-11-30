// FASTQDrawerCloseSheetBrandingTests.swift - The FASTQ drawer's not-saved sheet carries the app's icon, as the Quit sheet does
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane W14-3 of backlog-zero 2026-11-29, row FASTQ-DRAWER-CLOSE-SHEET-UNBRANDED (S4, UX). The Quit sheet of the same edit
// calls `applyLungfishBranding()`, which puts the running application's icon on the alert. The sheet on leaving the
// dataset and the one on closing the window never called it, so they showed AppKit's own default icon, a different
// image from the application's.
//
// A branded alert holds the application's icon object itself, and an alert never branded holds AppKit's default, which
// is another object, so the test compares the two by identity. It leaves the application's icon as it is, since
// assigning `applicationIconImage` rewrites the one shared image for every test after it.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class FASTQDrawerCloseSheetBrandingTests: XCTestCase {
    func testTheSheetOnLeavingAndTheSheetOnClosingCarryTheIconOfABrandedAlert() {
        let branded = NSAlert().applyLungfishBranding()
        XCTAssertTrue(branded.icon === NSApplication.shared.applicationIconImage,
                      "Precondition: a branded alert carries the application's icon")

        let edit = UnkeptFASTQDrawerEdit(
            datasetURL: URL(fileURLWithPath: "/nonexistent/W14-3/reads.fastq"), reason: "The folder cannot be written.", window: nil
        )
        for (sheet, alert) in [
            ("the sheet on leaving", ViewerViewController.unkeptFASTQDrawerEditAlert(edit)),
            ("the sheet on closing", ViewerViewController.unkeptFASTQDrawerEditAlert(edit, closingWindow: true)),
        ] {
            XCTAssertTrue(alert.icon === branded.icon, "\(sheet) does not carry the icon of a branded alert")
        }
    }

    /// Control: the Quit sheet of the same edit, which has always been branded, passes the same comparison.
    func testTheQuitSheetCarriesTheIconOfABrandedAlert() {
        let branded = NSAlert().applyLungfishBranding()
        let edit = UnkeptFASTQDrawerEdit(
            datasetURL: URL(fileURLWithPath: "/nonexistent/W14-3/reads.fastq"), reason: "The folder cannot be written.", window: nil
        )
        XCTAssertTrue(FASTQDrawerEditQuitConfirmation.makeAlert(unkept: [edit]).icon === branded.icon,
                      "the Quit sheet does not carry the icon of a branded alert")
    }
}
