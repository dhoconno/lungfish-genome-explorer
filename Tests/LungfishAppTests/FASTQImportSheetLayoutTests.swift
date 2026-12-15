// FASTQImportSheetLayoutTests.swift - The Import FASTQ sheet's rows under the second separator fit what shows
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
import LungfishIO
@testable import LungfishApp

/// The rows under the sheet's second separator sit in one stack (lane L3 SHEET-STACK). A hidden row takes no room, every
/// labelled row shares one label column, Import sits 20 points under the last row that shows, and the sheet's window
/// grows and shrinks with the rows. Each frame is an alignment rectangle in the sheet's coordinates, read after layout
/// in a window, which is the rectangle Auto Layout places.
@MainActor
final class FASTQImportSheetLayoutTests: XCTestCase {
    /// The space above the downsample rows, from the row above them that shows.
    private let rowGap: CGFloat = 12
    /// The space between the last row that shows and Import, and between Import and the sheet's bottom edge.
    private let importGap: CGFloat = 20
    private static let recipeTitle = "Apply processing recipe after import"
    private static let tiledTitle = "Tiled (overlapping) amplicons"

    /// A sheet in a window that the test closes at its end.
    private func sheet(
        _ platform: LungfishIO.SequencingPlatform = .illumina, _ recipeOptions: [FASTQImportSheetRecipeOption]? = nil
    ) -> LaidOutSheet {
        let sheet = LaidOutSheet(platform: platform, recipeOptions: recipeOptions)
        addTeardownBlock { sheet.window.close() }
        return sheet
    }

    // MARK: - Hidden rows take no room

    /// The owner's whitespace (bundle panel 2026-12-14), on the Import Protocol popup (lane L4): under Tiled
    /// (overlapping) amplicons the downsample checkbox sits one row gap under the popup, and no row between them keeps
    /// room while it is hidden. Under Standard import the recipe checkbox takes that place and no downsample row shows.
    func testUnderTheTiledProtocolTheDownsampleRowsSitOneRowGapUnderThePopup() throws {
        let sheet = sheet()
        let standardPopup = sheet.box(try sheet.popup(offering: Self.tiledTitle))
        let recipe = sheet.box(try sheet.button(Self.recipeTitle))
        XCTAssertEqual(standardPopup.minY - recipe.maxY, rowGap, accuracy: 0.5, "popup \(standardPopup), recipe \(recipe)")
        XCTAssertTrue(sheet.controller.ampliconDownsampleControls.checkbox.isHiddenOrHasHiddenAncestor)

        try sheet.chooseProtocol(Self.tiledTitle)
        let popup = sheet.box(try sheet.popup(offering: Self.tiledTitle))
        let downsample = sheet.box(sheet.controller.ampliconDownsampleControls.checkbox)
        XCTAssertEqual(popup.minY - downsample.maxY, rowGap, accuracy: 0.5, "popup \(popup), downsample \(downsample)")
        let between = sheet.shownControls().filter {
            let box = sheet.box($0)
            return box.maxY > downsample.maxY + 0.5 && box.minY < popup.minY - 0.5
        }
        XCTAssertTrue(between.isEmpty, "shown between the popup and the checkbox: \(between.map { sheet.describe($0) })")
    }

    /// Above the separator, Compression Level sits one row under Compression Tool while the Trim Galore line is hidden,
    /// and the hidden line keeps no room (lane L3, finding F2).
    func testCompressionLevelSitsOneRowUnderCompressionToolWhileTheToolLineIsHidden() throws {
        let sheet = sheet()
        let rows = sheet.labelledRows()
        let tool = try XCTUnwrap(rows.first { $0.text == "Compression Tool:" }, "rows \(rows.map(\.text))")
        let level = try XCTUnwrap(rows.first { $0.text == "Compression Level:" })
        XCTAssertEqual(tool.label.minY - level.label.maxY, 10, accuracy: 0.5, "tool \(tool.label), level \(level.label)")
    }

    // MARK: - One label column

    /// Every labelled row puts its label in one column and its first control in the next one, as the Platform row
    /// does. The Illumina sheet shows the downsample rows, and the ONT barcode recipe shows the barcode and folder rows.
    func testEveryLabelledRowSharesOneLabelColumnAndOneControlColumn() throws {
        let illumina = sheet()
        try illumina.chooseProtocol(Self.tiledTitle)
        illumina.controller.ampliconDownsampleControls.checkbox.performClick(nil)
        illumina.layout()
        let barcode = sheet(.oxfordNanopore, [.ontPacBioBarcodeDemux])
        try barcode.button(Self.recipeTitle).performClick(nil)
        barcode.layout()

        let cases: [(String, LaidOutSheet, [String])] = [
            ("Illumina", illumina, ["Platform:", "Pairing:", "Compression Level:", "Import Protocol:", "Reads per Amplicon:",
                                    "Primer Scheme:"]),
            ("ONT barcode recipe", barcode, ["Platform:", "Compression Level:", "Import Protocol:", "Barcode Sheet:",
                                             "Demux Folder:"]),
        ]
        for (name, sheet, required) in cases {
            let rows = sheet.labelledRows()
            XCTAssertTrue(Set(required).isSubset(of: rows.map(\.text)), "\(name): rows \(rows.map(\.text))")
            let platform = try XCTUnwrap(rows.first { $0.text == "Platform:" }, name)
            for row in rows {
                XCTAssertEqual(row.label.minX, platform.label.minX, accuracy: 0.5, "\(name): the label of \(row.text)")
                XCTAssertEqual(row.control.minX, platform.control.minX, accuracy: 0.5, "\(name): the control of \(row.text)")
            }
        }

        // Choose Reference has no label and starts in the control column, under the primer scheme popup (L3 UX review
        // SF2). The rows show only under the tiled protocol.
        let reference = sheet()
        try reference.chooseProtocol(Self.tiledTitle)
        reference.controller.ampliconDownsampleControls.checkbox.performClick(nil)
        reference.controller.ampliconDownsampleControls.chooseBEDFile(URL(fileURLWithPath: "/s/lab.bed"))
        reference.layout()
        let referenceButton = reference.controller.ampliconDownsampleControls.referenceButton
        XCTAssertFalse(referenceButton.isHiddenOrHasHiddenAncestor, "a BED file with no reference asks for one")
        let schemeRow = try XCTUnwrap(reference.labelledRows().first { $0.text == "Primer Scheme:" }, "the Primer Scheme row")
        XCTAssertEqual(reference.box(referenceButton).minX, schemeRow.control.minX, accuracy: 0.5,
                       "Choose Reference starts in the control column")
    }

    // MARK: - Import under the last row

    /// Import sits 20 points under the last row that shows and 20 points above the sheet's bottom edge, and every
    /// control that shows lies inside the sheet, in each state that adds or removes rows.
    func testImportSitsTwentyPointsUnderTheLastRowThatShows() throws {
        let recipeOff = sheet()
        let recipeOn = sheet()
        try recipeOn.button(Self.recipeTitle).performClick(nil)
        let redLine = sheet()
        try redLine.chooseProtocol(Self.tiledTitle)
        redLine.controller.ampliconDownsampleControls.checkbox.performClick(nil)
        redLine.controller.ampliconDownsampleControls.chooseBEDFile(URL(fileURLWithPath: "/s/lab.bed"))
        let barcode = sheet(.oxfordNanopore, [.ontPacBioBarcodeDemux])
        try barcode.button(Self.recipeTitle).performClick(nil)

        for (name, sheet) in [("recipe off", recipeOff), ("recipe on", recipeOn), ("downsample with its red line", redLine),
                              ("ONT barcode recipe", barcode)] {
            sheet.layout()
            let importButton = try sheet.button("Import")
            let importBox = sheet.box(importButton)
            let rows = sheet.shownControls().filter { $0 !== importButton && ($0 as? NSButton)?.title != "Cancel" }
            let last = try XCTUnwrap(rows.min { sheet.box($0).minY < sheet.box($1).minY }, name)
            XCTAssertEqual(sheet.box(last).minY - importBox.maxY, importGap, accuracy: 0.5,
                           "\(name): Import \(importBox) under \(sheet.describe(last))")
            XCTAssertEqual(importBox.minY, importGap, accuracy: 0.5, "\(name): Import above the bottom edge")
            for control in rows {
                XCTAssertTrue(sheet.view.bounds.contains(sheet.box(control)),
                              "\(name): \(sheet.describe(control)) leaves the sheet \(sheet.view.bounds)")
            }
        }
    }

    // MARK: - The sheet fits

    /// The sheet keeps its width, is shorter with the recipe off than on, and its window follows each change.
    func testTheSheetIsShorterWithTheRecipeOffAndItsWindowFollowsTheRows() throws {
        let sheet = sheet()
        let off = sheet.view.fittingSize.height
        XCTAssertEqual(sheet.contentHeight, off, accuracy: 0.5, "the window fits the rows with the recipe off")
        XCTAssertEqual(sheet.view.frame.width, 560, accuracy: 0.5)

        try sheet.button(Self.recipeTitle).performClick(nil)
        sheet.layout()
        let on = sheet.view.fittingSize.height
        XCTAssertLessThan(off, on, "the recipe's rows add height")
        XCTAssertEqual(sheet.contentHeight, on, accuracy: 0.5, "the window grows with the recipe's rows")

        try sheet.button(Self.recipeTitle).performClick(nil)
        sheet.layout()
        XCTAssertEqual(sheet.contentHeight, off, accuracy: 0.5, "the window shrinks back")
        XCTAssertEqual(sheet.view.frame.width, 560, accuracy: 0.5)
    }

    /// The tiled protocol's rows make the sheet taller, and its fitting height drops when the protocol goes back to
    /// Standard import (exit check X3).
    func testTheFittingHeightDropsWhenTheProtocolGoesBackToStandard() throws {
        let sheet = sheet()
        let standard = sheet.view.fittingSize.height
        try sheet.chooseProtocol(Self.tiledTitle)
        let tiled = sheet.view.fittingSize.height
        XCTAssertGreaterThan(tiled, standard, "the downsample rows add height")
        XCTAssertEqual(sheet.contentHeight, tiled, accuracy: 0.5, "the window grows with them")
        try sheet.chooseProtocol("Standard import")
        XCTAssertEqual(sheet.view.fittingSize.height, standard, accuracy: 0.5, "the fitting height drops")
        XCTAssertEqual(sheet.contentHeight, standard, accuracy: 0.5, "the window shrinks back")
    }

    // MARK: - The keyboard

    /// A row that shows after the window is made joins the key view loop, so Tab reaches it.
    func testARowShownLaterJoinsTheKeyViewLoop() throws {
        let sheet = sheet(.oxfordNanopore, [.ontPacBioBarcodeDemux])
        try sheet.button(Self.recipeTitle).performClick(nil)
        sheet.layout()
        let folderName = FASTQImportConfigSheet.defaultDemultiplexFolderName(for: URL(fileURLWithPath: "/in/S1_R1.fastq.gz"))
        let folderField = try XCTUnwrap(
            sheet.descendants(of: NSTextField.self).first { $0.isEditable && $0.stringValue == folderName },
            "the Demux Folder field"
        )
        XCTAssertFalse(folderField.isHiddenOrHasHiddenAncestor)
        var loop: [NSView] = []
        var next = sheet.window.contentView?.nextKeyView
        while let view = next, !loop.contains(where: { $0 === view }), loop.count < 200 {
            loop.append(view)
            next = view.nextKeyView
        }
        XCTAssertTrue(loop.contains { $0 === folderField }, "loop: \(loop.map { sheet.describe($0) })")
    }

    /// AppKit reads a view's children in subview order (`ViewportHostAccessibilityOrderTests`), so the rows' stack comes
    /// before Import and Cancel, as a person sees them from the top. The Import Protocol popup is read before them
    /// (L3 and L4 UX reviews, SF1).
    func testVoiceOverReadsTheProtocolAndTheRowsBeforeImportAndCancel() throws {
        let sheet = sheet()
        try sheet.chooseProtocol(Self.tiledTitle)
        let children = sheet.view.subviews
        func position(of control: NSView) throws -> Int {
            try XCTUnwrap(children.firstIndex { $0 === control || control.isDescendant(of: $0) }, "no subview holds \(control)")
        }
        let popup = try position(of: try sheet.popup(offering: Self.tiledTitle))
        let downsample = try position(of: sheet.controller.ampliconDownsampleControls.checkbox)
        let importIndex = try position(of: try sheet.button("Import"))
        let cancelIndex = try position(of: try sheet.button("Cancel"))
        XCTAssertLessThan(max(popup, downsample), min(importIndex, cancelIndex),
                          "the rows are read before Import and Cancel: \(children.map { type(of: $0) })")
    }
}

// MARK: - A sheet laid out in a window

/// An Import FASTQ sheet in a window that is never shown, laid out as AppKit lays out the sheet.
@MainActor
private final class LaidOutSheet {
    let controller: FASTQImportConfigSheet
    let window: NSWindow
    var view: NSView { controller.view }

    init(platform: LungfishIO.SequencingPlatform = .illumina, recipeOptions: [FASTQImportSheetRecipeOption]? = nil) {
        controller = FASTQImportConfigSheet(
            pairs: [FASTQFilePair(r1: URL(fileURLWithPath: "/in/S1_R1.fastq.gz"), r2: nil)],
            detectedPlatform: platform,
            recipeOptions: recipeOptions
        )
        window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        layout()
    }

    func layout() { view.layoutSubtreeIfNeeded() }

    /// The window's content height, the height a person sees.
    var contentHeight: CGFloat { window.contentRect(forFrameRect: window.frame).height }

    /// `control`'s alignment rectangle in the sheet's coordinates.
    func box(_ control: NSView) -> NSRect {
        view.convert(control.alignmentRect(forFrame: control.frame), from: control.superview)
    }

    func describe(_ control: NSView) -> String {
        let name = (control as? NSButton)?.title ?? (control as? NSTextField)?.stringValue ?? ""
        return "\(type(of: control)) '\(name)' \(box(control))"
    }

    func button(_ title: String) throws -> NSButton {
        try XCTUnwrap(descendants(of: NSButton.self).first { $0.title == title }, "no button titled \(title)")
    }

    /// The popup with an item titled `title`.
    func popup(offering title: String) throws -> NSPopUpButton {
        try XCTUnwrap(descendants(of: NSPopUpButton.self).first { $0.item(withTitle: title) != nil }, "no popup offers \(title)")
    }

    /// Picks `title` in the Import Protocol popup as a click does.
    func chooseProtocol(_ title: String) throws {
        let popup = try popup(offering: title)
        popup.selectItem(withTitle: title)
        popup.sendAction(popup.action, to: popup.target)
        layout()
    }

    func descendants<T: NSView>(of type: T.Type, in root: NSView? = nil) -> [T] {
        (root ?? view).subviews.flatMap { subview -> [T] in
            ((subview as? T).map { [$0] } ?? []) + descendants(of: type, in: subview)
        }
    }

    /// Every control a person sees, with some height.
    func shownControls() -> [NSControl] {
        descendants(of: NSControl.self).filter { !$0.isHiddenOrHasHiddenAncestor && box($0).height > 0 }
    }

    /// Each shown one-line label that ends in a colon, with the nearest control that shows to its right on its row.
    func labelledRows() -> [(text: String, label: NSRect, control: NSRect)] {
        let controls = shownControls()
        return controls.compactMap { control -> (text: String, label: NSRect, control: NSRect)? in
            guard let label = control as? NSTextField, !label.isEditable, label.stringValue.hasSuffix(":"),
                  !label.stringValue.contains("\n") else { return nil }
            let labelBox = box(label)
            let right = controls.map(box).filter {
                $0.minX >= labelBox.maxX - 0.5 && $0.midY >= labelBox.minY - 4 && $0.midY <= labelBox.maxY + 4
            }
            guard let first = right.min(by: { $0.minX < $1.minX }) else { return nil }
            return (label.stringValue, labelBox, first)
        }
    }
}
