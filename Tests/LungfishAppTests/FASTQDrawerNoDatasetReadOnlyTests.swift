// FASTQDrawerNoDatasetReadOnlyTests.swift - A FASTQ drawer with no FASTQ file of its own takes no edit it cannot keep
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// backlog-zero lane W5-8, FASTQ-DRAWER-NO-DATASET-EDIT-LOST (ruling UX-a). A dashboard opened with no dataset URL
// (`displayFASTQDataset(fastqURL: nil)`, from a derived view) let the person edit the drawer's samples, and Save then
// did nothing and leaving dropped the edit, both with no words. With no dataset the drawer is now read-only and says
// why.

import AppKit
import XCTest
@testable import LungfishApp

@MainActor
final class FASTQDrawerNoDatasetReadOnlyTests: XCTestCase {
    func testADrawerWithNoDatasetTurnsSaveAndTheCellsOffAndSaysWhy() throws {
        let drawer = FASTQMetadataDrawerView()

        drawer.configure(fastqURL: nil, metadata: nil)

        let save = try XCTUnwrap(Self.button(sending: "saveClicked:", in: drawer), "the drawer has no Save")
        XCTAssertFalse(save.isEnabled, "Save is on in a drawer with nowhere to save")
        for action in ["addClicked:", "removeClicked:", "importClicked:"] {
            XCTAssertEqual(Self.button(sending: action, in: drawer)?.isEnabled, false, "\(action) is on in a drawer with nowhere to save")
        }
        let (table, column) = try Self.sampleNameColumn(in: drawer)
        XCTAssertEqual(
            (drawer as NSTableViewDelegate).tableView?(table, shouldEdit: column, row: 0), false,
            "the sample cells can be edited in a drawer with nowhere to save"
        )
        XCTAssertEqual(
            Self.statusLine(of: drawer), "These settings cannot be saved here, since this view has no FASTQ file of its own.",
            "the read-only drawer does not say why"
        )
        XCTAssertEqual(Self.controls(sending: "preferredSetChanged:", in: drawer).map(\.isEnabled), [false],
                       "the Preferred Set popup is on in a drawer with nowhere to save")

        // Review W5-8 B1 (ruling R3): the Demux tab's kit, step fields, kit import and removal and Detect go off too,
        // also after the tab's own refresh. Demultiplex…, Primer Trim and Dedup stay on.
        Self.assertDemuxEditControls(in: drawer, areOn: false, when: "in a drawer with nowhere to save")
        drawer.selectDemuxTab()
        Self.assertDemuxEditControls(in: drawer, areOn: false, when: "on the Demux tab of a drawer with nowhere to save")
        XCTAssertEqual(Self.controls(sending: "stepDemultiplexClicked:", in: drawer).map(\.isEnabled), [true],
                       "Demultiplex\u{2026} is off, so its refusal cannot say what to do")
    }

    /// The control: a drawer given a dataset after one with none has Save and the cells on again, and its usual line.
    func testADrawerWithADatasetKeepsSaveAndTheCellsOn() throws {
        let drawer = FASTQMetadataDrawerView()
        drawer.configure(fastqURL: nil, metadata: nil)

        drawer.configure(fastqURL: FileManager.default.temporaryDirectory.appendingPathComponent("w5-8-never-read.fastq"), metadata: nil)

        XCTAssertEqual(Self.button(sending: "saveClicked:", in: drawer)?.isEnabled, true, "Save is off in a drawer with a dataset")
        for action in ["addClicked:", "removeClicked:", "importClicked:"] {
            XCTAssertEqual(Self.button(sending: action, in: drawer)?.isEnabled, true, "\(action) is off in a drawer with a dataset")
        }
        let (table, column) = try Self.sampleNameColumn(in: drawer)
        XCTAssertNotEqual(
            (drawer as NSTableViewDelegate).tableView?(table, shouldEdit: column, row: 0), false,
            "the sample cells cannot be edited in a drawer with a dataset"
        )
        XCTAssertEqual(Self.statusLine(of: drawer), "No FASTQ sample metadata loaded.")
        XCTAssertEqual(Self.controls(sending: "preferredSetChanged:", in: drawer).map(\.isEnabled), [true],
                       "the Preferred Set popup is off in a drawer with a dataset")
        Self.assertDemuxEditControls(in: drawer, areOn: true, when: "in a drawer with a dataset")
        drawer.selectDemuxTab()
        Self.assertDemuxEditControls(in: drawer, areOn: true, when: "on the Demux tab of a drawer with a dataset")
    }

    // MARK: - Fixture

    /// The Demux tab's controls that change saved settings or start Detect. With a dataset, Remove Custom Kit follows
    /// its kit rule and the location control its symmetry rule, so the on check leaves them out.
    private static func assertDemuxEditControls(
        in drawer: NSView, areOn: Bool, when: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let actions = ["stepKitChanged:", "stepDetailChanged:", "stepScoutClicked:", "importCustomKitClicked:"]
            + (areOn ? [] : ["removeCurrentCustomKitClicked:"])
        for action in actions {
            let found = controls(sending: action, in: drawer).filter { !areOn || !($0 is NSSegmentedControl) }
            XCTAssertFalse(found.isEmpty, "the drawer has no control sending \(action)", file: file, line: line)
            for control in found where control.isEnabled != areOn {
                XCTFail("\(action) is \(areOn ? "off" : "on") \(when) (\(type(of: control)))", file: file, line: line)
            }
        }
    }

    private static func controls(sending action: String, in drawer: NSView) -> [NSControl] {
        views(in: drawer).compactMap { $0 as? NSControl }.filter { $0.action == Selector((action)) }
    }

    private static func views(in view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + views(in: $0) }
    }

    private static func statusLine(of drawer: NSView) -> String? {
        views(in: drawer).compactMap { $0 as? FASTQDrawerStatusLabel }.first?.stringValue
    }

    private static func button(sending action: String, in drawer: NSView) -> NSButton? {
        views(in: drawer).compactMap { $0 as? NSButton }.first { $0.action == Selector((action)) }
    }

    private static func sampleNameColumn(in drawer: NSView) throws -> (NSTableView, NSTableColumn) {
        let table = try XCTUnwrap(
            views(in: drawer).compactMap { $0 as? NSTableView }.first { $0.tableColumn(withIdentifier: .init("sampleName")) != nil },
            "the drawer has no sample table"
        )
        return (table, try XCTUnwrap(table.tableColumn(withIdentifier: .init("sampleName"))))
    }
}
