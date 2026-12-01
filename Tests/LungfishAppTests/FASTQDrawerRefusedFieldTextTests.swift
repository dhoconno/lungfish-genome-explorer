// FASTQDrawerRefusedFieldTextTests.swift - A Demux step field says what it takes when its formatter refuses the text
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero wave 2, lane X7-1, row FASTQ-DRAWER-REFUSED-FIELD-TEXT-DROPPED. The Error Rate, Min Overlap, 5' and 3'
// Distance and Min Insert fields each carry a number formatter. Text it refuses, such as `abc` or an error rate of 0.9,
// was dropped with only a beep: the drawer ended the edit, the field refused to end it, and the drawer went on without
// a word, so a person who then closed the window or pressed Save never learned that the value was not taken. Each case
// types into the field's own field editor, presses neither Return nor Tab, and lets the drawer end the edit as Save,
// Demultiplex, Detect and every way out of the drawer do.

import AppKit
import XCTest
import LungfishIO
@testable import LungfishApp

@MainActor
final class FASTQDrawerRefusedFieldTextTests: XCTestCase {
    /// The drawer alone in a window, on the Demux tab, naming a dataset that is never read.
    private func hostedDemuxDrawer() -> (FASTQMetadataDrawerView, NSWindow) {
        let drawer = FASTQMetadataDrawerView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1237, height: 420), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = drawer
        drawer.configure(
            fastqURL: FileManager.default.temporaryDirectory.appendingPathComponent("x7-1-refused-never-read.fastq"),
            metadata: FASTQDemultiplexMetadata(sampleAssignments: [
                FASTQSampleBarcodeAssignment(sampleID: "bc01", sampleName: "Saved name", forwardBarcodeID: "bc01"),
            ])
        )
        window.makeKeyAndOrderFront(nil)
        drawer.selectDemuxTab()
        drawer.layoutSubtreeIfNeeded()
        addTeardownBlock { @MainActor in
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }
        return (drawer, window)
    }

    private static func views(in view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { views(in: $0) }
    }

    private func control<T: NSView>(_ type: T.Type, labelled label: String, in drawer: NSView) throws -> T {
        try XCTUnwrap(
            Self.views(in: drawer).compactMap { $0 as? T }.first { $0.accessibilityLabel() == label },
            "the Demux tab has no \(label) control"
        )
    }

    private func texts(in drawer: NSView) -> [String] {
        Self.views(in: drawer).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    /// Types `text` into the field with the accessibility label `label`, with Advanced on, and ends the edit as the drawer
    /// does before it saves, hands on its plan or closes. Returns the words the drawer shows afterwards.
    private func typeRefusedText(
        _ text: String, intoFieldLabelled label: String, of drawer: FASTQMetadataDrawerView, in window: NSWindow
    ) throws -> [String] {
        let advanced = try control(NSButton.self, labelled: "Show advanced demultiplexing options", in: drawer)
        if advanced.state == .off { advanced.performClick(nil) }
        let field = try control(NSTextField.self, labelled: label, in: drawer)
        XCTAssertFalse(field.isHiddenOrHasHiddenAncestor, "Precondition: the \(label) field is on screen")
        XCTAssertTrue(window.makeFirstResponder(field), "Precondition: the \(label) field took the focus")
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the field did not start an edit")
        editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        XCTAssertTrue((editor.delegate as? NSTextField) === field, "Precondition: the text is still being typed in the field")
        drawer.endCellEditing()
        return texts(in: drawer)
    }

    func testAnErrorRateTheFieldRefusesSaysTheRangeItTakes() throws {
        let (drawer, window) = hostedDemuxDrawer()
        let words = try typeRefusedText("0.9", intoFieldLabelled: "Error rate", of: drawer, in: window)
        XCTAssertTrue(words.contains("Error Rate takes a number from 0.01 to 0.50. '0.9' was not used."), "\(words)")
    }

    func testAMinOverlapTheFieldRefusesSaysTheRangeItTakes() throws {
        let (drawer, window) = hostedDemuxDrawer()
        let words = try typeRefusedText("abc", intoFieldLabelled: "Minimum overlap", of: drawer, in: window)
        XCTAssertTrue(words.contains("Min Overlap takes a whole number from 1 to 50. 'abc' was not used."), "\(words)")
    }

    func testADistanceTheFieldRefusesNamesTheEndAndSaysTheRangeItTakes() throws {
        let (drawer, window) = hostedDemuxDrawer()
        let words = try typeRefusedText("501", intoFieldLabelled: "Maximum search distance from 3-prime end", of: drawer, in: window)
        XCTAssertTrue(words.contains("3' Distance takes a whole number from 0 to 500. '501' was not used."), "\(words)")
    }

    /// Min Insert shows in an asymmetric step, which a dual-index kit sets.
    func testAMinInsertTheFieldRefusesSaysTheRangeItTakes() throws {
        let (drawer, window) = hostedDemuxDrawer()
        let kit = try XCTUnwrap(BarcodeKitRegistry.kit(byID: "pacbio-sequel-96-v2"))
        let popup = try control(NSPopUpButton.self, labelled: "Step barcode kit", in: drawer)
        popup.selectItem(withTitle: kit.displayName)
        popup.sendAction(popup.action, to: popup.target)
        let words = try typeRefusedText(
            "abc", intoFieldLabelled: "Minimum insert length between barcode hits", of: drawer, in: window
        )
        XCTAssertTrue(words.contains("Min Insert takes a whole number from 0 to 50000. 'abc' was not used."), "\(words)")
    }
}
