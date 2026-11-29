// MainWindowController+FASTQDrawerKeep.swift - Closing a project window keeps the FASTQ drawer's waiting edit
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit

extension MainWindowController {
    /// The window whose close OK on the close sheet is retrying, set only while that one `performClose` runs. It is
    /// the one close that may go on over the edit the sheet reported (lane F2's review).
    private static var closeRetriedByCloseSheetOK: ObjectIdentifier?

    /// FASTQ-DRAWER-EDIT-LOST-ON-QUIT, the close button and Cmd-W. No route clears the viewer on this way out (see
    /// `windowWillClose`), so an edit waiting in the FASTQ drawer is saved first, through Save's own path. When it
    /// cannot be written, the select route's sheet goes on this window and the close waits until the person has read
    /// it, so the words are seen. Then the window closes: the sheet offers no Cancel, as a close is not held for it.
    /// Returns whether the close may go on now.
    func keepFASTQDrawerEditBeforeClose(_ sender: NSWindow) -> Bool {
        guard let viewer = mainSplitViewController?.viewerController,
              let unkept = viewer.keepWaitingFASTQDrawerEditReportingFailure() else { return true }
        // OK on the close sheet closes the window again, and the edit the sheet reported does not hold that one close.
        guard Self.closeRetriedByCloseSheetOK != ObjectIdentifier(sender) else { return true }
        // The close sheet for this edit is up, or its OK is on the way: this close waits for it, and no second sheet
        // queues behind it (lane F2 round 3). A close that does not go on takes the mark down again (below).
        guard !viewer.fastqDrawerEditReportedByCloseSheet else { return false }
        let alert = ViewerViewController.unkeptFASTQDrawerEditAlert(unkept, closingWindow: true)
        // This sheet is the person's one report of the edit. Marked as it goes up, since the dashboard can go before
        // OK, and a second sheet from the drawer's teardown would hold the window open (CSA-CLOSE-S2). Quit does not
        // read the mark.
        viewer.fastqDrawerEditReportedByCloseSheet = true
        ViewerViewController.presentUnkeptFASTQDrawerEditBeforeClose(alert, sender) { [weak viewer, weak sender] in
            guard let sender else { return }
            Self.closeRetriedByCloseSheetOK = ObjectIdentifier(sender)
            sender.performClose(nil)
            // The window's own close took the retry and marked the edit kept (`windowWillClose`).
            guard Self.closeRetriedByCloseSheetOK == ObjectIdentifier(sender) else { return }
            Self.closeRetriedByCloseSheetOK = nil
            // A close that did not go on, or that a running operation holds, leaves the drawer with the edit still
            // waiting, so Quit asks of it (CSA-CLOSE-KEPT-BEFORE-CLOSE-THAT-DOES-NOT-GO-ON), and an edit made in it
            // next is new to the person.
            viewer?.fastqDrawerEditReportedByCloseSheet = false
        }
        return false
    }

    /// From `windowWillClose`, which every close of the window reaches. When it is the close OK on the close sheet
    /// retried, the person has read that the edit was not saved, and the drawer goes with the window.
    func keepFASTQDrawerEditReportedAsTheWindowCloses(_ window: NSWindow?) {
        guard let window, Self.closeRetriedByCloseSheetOK == ObjectIdentifier(window) else { return }
        Self.closeRetriedByCloseSheetOK = nil
        mainSplitViewController?.viewerController?.fastqMetadataDrawerView?.markSettingsKept()
    }
}
