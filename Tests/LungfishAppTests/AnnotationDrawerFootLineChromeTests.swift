// AnnotationDrawerFootLineChromeTests.swift - The foot line of the annotation drawer stays under the chips
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Backlog-zero lane X8-6, FOOTLINE-OVERPRINTS-CHIPS (with FOOTLINE-OVERPRINT-THRESHOLDS-NARROW). The foot line had no
// height cap, and its floor stopped it only at the drawer's top, so its words printed over the filter chips and the table
// header in a short drawer. The drawer stands 455 pt and 521 pt wide here, with one missing track (a short name and a name
// of 80 characters) and with six. The chrome above the table is the search bar and the chip bar.

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishCore
@testable import LungfishIO
@testable import LungfishOperations
import LungfishTestSupport

@MainActor
final class AnnotationDrawerFootLineChromeTests: XCTestCase {
    private static let drawerBudget = WaitBudget.standard.raised(to: .seconds(30))

    private var scratch: URL!

    override func setUp() async throws {
        try await super.setUp()
        scratch = try TestTempDirectory.make(prefix: "drawer-foot-line-chrome")
    }

    override func tearDown() async throws {
        if let scratch { TestTempDirectory.cleanup(scratch) }
        scratch = nil
        try await super.tearDown()
    }

    /// The drawer heights of the walk. 150 pt is under the 166 pt where one missing track overprints, 180 pt is the
    /// 80-character name at a 455 pt pane (FOOTLINE-OVERPRINT-THRESHOLDS-NARROW), 221 pt is the top of the saved heights
    /// that are restored as they are, and 300 pt is the default.
    private static let heights: [CGFloat] = [150, 180, 221, AnnotationDrawerSizing.defaultHeight]

    /// At every height the foot line is hidden or starts at or under the bottom of the chip bar. At the base its floor was
    /// the drawer's top, so its first lines printed over the chips whenever its words were taller than the room under them.
    func testTheFootLineStaysUnderTheChipsInPanesOf455And521Points() async throws {
        let longName = String(String(repeating: "Conserved element ", count: 6).prefix(80))
        let cases: [(label: String, names: [String])] = [
            ("one track", ["Genes", "Repeat Regions"]),
            ("one track of 80 characters", ["Genes", longName]),
            ("six tracks", ["Genes"] + (1...6).map { "Annotation track number \($0)" }),
        ]
        var violations: [String] = []
        for width in [CGFloat(455), CGFloat(521)] {
            for item in cases {
                let bundle = try AnnotationDrawerBundleFixture.makeBundle(
                    in: scratch, named: "\(item.label) \(Int(width))", trackNames: item.names, openedCount: 1
                )
                let (viewer, drawer) = try await showDrawer(of: bundle, width: width)
                defer { viewer.clearBundleDisplay() }
                let heightConstraint = try XCTUnwrap(viewer.annotationDrawerHeightConstraint, "the drawer has no height constraint")
                let label = try XCTUnwrap(Self.footLabel(of: drawer), "\(item.label): the drawer shows no foot line")
                for height in Self.heights {
                    heightConstraint.constant = height
                    for _ in 0..<3 { viewer.view.layoutSubtreeIfNeeded() }
                    let chips = Self.span(of: drawer.chipBar, in: drawer)
                    let line = Self.span(of: label, in: drawer)
                    print("X8-6 foot line, \(item.label), pane \(Int(width)), drawer \(Int(height)): line \(line), chips \(chips), "
                        + "hidden \(label.isHidden)")
                    XCTAssertFalse(
                        label.isHidden,
                        "\(item.label), pane \(Int(width)), drawer \(Int(height)): the foot line shows where the drawer leaves it a line"
                    )
                    if !label.isHidden, line.top < chips.bottom - 0.5 {
                        violations.append(
                            "\(item.label), pane \(Int(width)), drawer \(Int(height)): the line starts \(line.top) pt under the "
                                + "drawer's top and the chips end at \(chips.bottom)"
                        )
                    }
                }
            }
        }
        XCTAssertEqual(violations, [], "the foot line prints over the chips")
    }

    /// X8-6 review SF-3. Where the drawer leaves the foot line less room than one line under the chips, the foot line hides
    /// (`hideWhileCollapsed`, about 137 pt for one missing track at 455 pt), and a taller drawer shows it again. No other
    /// test goes under the hide point, so deleting the rule left every suite green.
    func testTheFootLineHidesWhereTheDrawerLeavesItNoRoomAndShowsAgain() async throws {
        let bundle = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "hide rule", trackNames: ["Genes", "Repeat Regions"], openedCount: 1
        )
        let (viewer, drawer) = try await showDrawer(of: bundle, width: 455)
        defer { viewer.clearBundleDisplay() }
        let heightConstraint = try XCTUnwrap(viewer.annotationDrawerHeightConstraint, "the drawer has no height constraint")
        let label = try XCTUnwrap(Self.footLabel(of: drawer), "the drawer shows no foot line")
        func settle(at height: CGFloat) {
            heightConstraint.constant = height
            for _ in 0..<3 { viewer.view.layoutSubtreeIfNeeded() }
        }
        settle(at: 120)
        XCTAssertTrue(label.isHidden, "at 120 pt the drawer leaves the foot line no room under the chips, so it hides")
        settle(at: 150)
        XCTAssertFalse(label.isHidden, "at 150 pt the foot line shows again")
        settle(at: 120)
        XCTAssertTrue(label.isHidden, "and hides again when the drawer is dragged shorter")
    }

    /// A foot line that gives up its lower lines to stay under the chips still holds all of its words, in its tooltip.
    func testTheFootLineCarriesItsWholeWordsInATooltip() async throws {
        let bundle = try AnnotationDrawerBundleFixture.makeBundle(
            in: scratch, named: "tooltip", trackNames: ["Genes", "Repeat Regions", "Conserved Elements"], openedCount: 1
        )
        let (viewer, drawer) = try await showDrawer(of: bundle, width: 455)
        defer { viewer.clearBundleDisplay() }
        let label = try XCTUnwrap(Self.footLabel(of: drawer), "the drawer shows no foot line")
        XCTAssertEqual(label.toolTip, label.stringValue, "the tooltip of the foot line holds its whole words")
    }

    // MARK: - Reads

    private static func footLabel(of drawer: AnnotationTableDrawerView) -> NSTextField? {
        drawer.subviews.first { $0.identifier == AnnotationDrawerIndexHandoff.missingTracksIdentifier } as? NSTextField
    }

    /// The top and the bottom of `view`, in points down from the top of the drawer, whichever way the drawer is flipped.
    private static func span(of view: NSView, in drawer: NSView) -> (top: CGFloat, bottom: CGFloat) {
        let frame = drawer.convert(view.bounds, from: view)
        return drawer.isFlipped
            ? (frame.minY, frame.maxY)
            : (drawer.bounds.maxY - frame.maxY, drawer.bounds.maxY - frame.minY)
    }

    /// Shows the bundle in a viewer `width` points wide, opens its drawer at the default height and hands it an index
    /// built the way the routes build one.
    private func showDrawer(
        of bundle: URL, width: CGFloat
    ) async throws -> (ViewerViewController, AnnotationTableDrawerView) {
        let viewer = ViewerViewController()
        _ = viewer.view
        viewer.view.frame = NSRect(x: 0, y: 0, width: width, height: 700)
        try viewer.displayBundle(at: bundle, mode: .sequence(name: "chr1", restoreViewState: false))
        viewer.view.layoutSubtreeIfNeeded()
        viewer.openAnnotationDrawerIfBundleHasData()
        let drawer = try XCTUnwrap(viewer.annotationDrawerView, "the drawer did not open")
        let reference = try XCTUnwrap(viewer.viewerView.currentReferenceBundle)
        let index = AnnotationSearchIndex()
        index.buildIndex(bundle: reference, chromosomes: [])
        viewer.annotationSearchIndex = index
        let settled = await waitUntil(budget: Self.drawerBudget) { !index.isBuilding && !drawer.isLoading }
        XCTAssertTrue(settled, "the drawer stayed in its loading state")
        let heightConstraint = try XCTUnwrap(viewer.annotationDrawerHeightConstraint, "the drawer has no height constraint")
        heightConstraint.constant = AnnotationDrawerSizing.defaultHeight
        viewer.view.layoutSubtreeIfNeeded()
        return (viewer, drawer)
    }
}
