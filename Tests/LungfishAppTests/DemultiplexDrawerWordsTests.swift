// DemultiplexDrawerWordsTests.swift - The Demux tab says what Demultiplex… does with its plan
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Phase 3.3 lane DEMUXPLAN, row DEMUX-SUMMARY-PROMISES-OUTPUTS (UX's D1c table, PASS-TABLE green row). The summary
// promised outputs from a plan no run read, and Save said no run reads it. With the plan wired, both say that
// Demultiplex… opens Demultiplex Barcodes with the plan.

import AppKit
import XCTest
import LungfishIO
import LungfishKit
@testable import LungfishApp

@MainActor
final class DemultiplexDrawerWordsTests: XCTestCase {
    private func texts(in view: NSView) -> [String] {
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { texts(in: $0) }
    }

    private func button(in view: NSView, where matches: (NSButton) -> Bool) -> NSButton? {
        if let button = view as? NSButton, matches(button) { return button }
        for subview in view.subviews {
            if let found = button(in: subview, where: matches) { return found }
        }
        return nil
    }

    private func button(titled title: String, in view: NSView) -> NSButton? {
        button(in: view) { $0.title == title }
    }

    func testDemuxTabSummaryDoesNotPromiseOutputs() {
        let drawer = FASTQMetadataDrawerView()
        drawer.selectDemuxTab()
        let words = texts(in: drawer)
        XCTAssertFalse(words.contains { $0.contains("Outputs will be created") }, "\(words)")
        XCTAssertTrue(
            // A sample with no reads makes no output, so the sentence says so (review DEMUXPLAN-BIO, should-fix 1).
            words.contains("Demultiplex\u{2026} opens Demultiplex Barcodes with this plan. It makes one output for each sample in the table that has reads."),
            "\(words)"
        )
        XCTAssertNotNil(button(titled: "Demultiplex\u{2026}", in: drawer), "the Demux tab has no Demultiplex\u{2026} control")
    }

    func testDemuxTabSaveSaysDemultiplexRunsThePlan() throws {
        let drawer = FASTQMetadataDrawerView()
        drawer.selectDemuxTab()
        // Its title reads "Save" on every tab (review W2-5-UX R4); the test finds it by its label.
        try XCTUnwrap(button(in: drawer) { $0.accessibilityLabel() == "Save metadata" }).performClick(nil)
        let words = texts(in: drawer)
        XCTAssertFalse(words.contains { $0.contains("No demultiplexing run reads this plan") }, "\(words)")
        XCTAssertTrue(words.contains("Saved with this dataset. Demultiplex\u{2026} runs it."), "\(words)")
    }

    func testScoutProceedWordsNameTheRunThatReadsThePlan() {
        let words = ViewerViewController.scoutProceedWords(count: 3)
        XCTAssertFalse(words.contains("No run reads it"), words)
        XCTAssertTrue(words.contains("Demultiplex\u{2026}"), words)
    }

    private func fields(in view: NSView) -> [NSTextField] {
        ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap { fields(in: $0) }
    }

    /// Review DEMUXPLAN, UX should-fix 2: a refusal runs to 170 characters and ends with the next step, so the status
    /// line wraps, and its tooltip holds the whole message.
    func testALongRefusalWrapsInTheStatusLine() throws {
        let drawer = FASTQMetadataDrawerView()
        drawer.selectDemuxTab()
        let message = String(repeating: "word ", count: 60)
        drawer.updateScoutStatus(message)
        let label = try XCTUnwrap(fields(in: drawer).first { $0.stringValue == message }, "the status line does not show the message")
        XCTAssertGreaterThan(label.maximumNumberOfLines, 1, "a long refusal runs on one line and cuts off its next step")
        XCTAssertEqual(label.cell?.wraps, true)
        XCTAssertEqual(label.toolTip, message)
        // The tooltip follows every message the drawer writes, so it never holds the refusal that came before.
        drawer.applySampleAssignmentsToCurrentStep([])
        XCTAssertEqual(label.toolTip, label.stringValue, "the tooltip kept an earlier message")
    }

    /// Sweep 2026-11-28, lane M1, row DEMUX-WINDOW-DISTANCE-NAME. The dialog and every refusal tell a person to set
    /// "5' Distance" and "3' Distance", so the tab names its two search fields the same way. It read "5' Window:" and
    /// "3' Window:", fields that no refusal names.
    func testDemuxTabNamesItsTwoSearchFieldsDistanceAsTheDialogAndTheRefusalsDo() {
        let drawer = FASTQMetadataDrawerView()
        drawer.selectDemuxTab()
        let words = texts(in: drawer)
        XCTAssertTrue(words.contains("5' Distance:"), "\(words)")
        XCTAssertTrue(words.contains("3' Distance:"), "\(words)")
        XCTAssertFalse(words.contains { $0.contains("Window") }, "a field still reads Window in \(words)")
    }

    /// Row DEMUX-REVERSE-UNEQUAL-FLANKS, option 1 (lane X5-2). The tab's two Distance labels and fields say what the dialog
    /// says about them, that each read is measured from its own ends and that reads of both strands with different flanks
    /// need each Distance at the larger. They carried no help before.
    func testDemuxTabDistanceLabelsAndFieldsCarryTheDialogsHelp() {
        let drawer = FASTQMetadataDrawerView()
        drawer.selectDemuxTab()
        let item = LungfishHelpContent.fastqDemultiplexDistance
        let help = "\(item.summary) \(item.detail ?? "")"
        let labels = ["5' Distance:", "3' Distance:"]
        let accessibility = ["Maximum search distance from 5-prime end", "Maximum search distance from 3-prime end"]
        func fields(in view: NSView) -> [NSTextField] {
            let own = (view as? NSTextField).map { field in
                labels.contains(field.stringValue) || accessibility.contains(field.accessibilityLabel() ?? "") ? [field] : []
            } ?? []
            return own + view.subviews.flatMap { fields(in: $0) }
        }
        let found = fields(in: drawer)
        XCTAssertEqual(found.count, 4, "two labels and two fields, found \(found.map(\.stringValue))")
        for field in found {
            XCTAssertEqual(field.toolTip, help, "\(field.stringValue) \(field.accessibilityLabel() ?? "")")
        }
    }
}
