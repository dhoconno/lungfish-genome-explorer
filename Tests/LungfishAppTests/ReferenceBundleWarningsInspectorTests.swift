// ReferenceBundleWarningsInspectorTests.swift - A reference bundle's warnings show in its Document tab
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GFF3-BED-END-PAST-CIRCULAR-LENGTH-CLIPPED, the app (C-CLIP review R1 and Backlog 1). The Inspector read a manifest's
// warnings for MHC and alignment bundles only, so a reference bundle's warnings, such as a feature cut at the end of
// its sequence, reached a person only through `lungfish-cli import`. The Document tab of a reference bundle now shows
// them in view, under its header, each a line with its record and feature, one VoiceOver element that reads the same
// words and offers the copy commands (design system, Where words go 1; UX 5).

import AppKit
import LungfishCore
import LungfishIO
import LungfishTestSupport
import SwiftUI
import ViewInspector
import XCTest
@testable import LungfishApp

@MainActor
final class ReferenceBundleWarningsInspectorTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
        try await super.tearDown()
    }

    static let message = "Feature \"geneA\" (gene) on topo ends at base 5010, past the end of the sequence at base 5000, so its last 10 "
        + "bases were left out."

    static func manifest(warnings: [BundleWarning]) -> BundleManifest {
        BundleManifest(
            name: "Topo", identifier: "org.lungfish.tests.reference-warnings",
            source: SourceInfo(organism: "Test organism", assembly: "topo"),
            warnings: warnings, recordStore: nil
        )
    }

    static let warning = BundleWarning(
        category: "annotation.import", code: "feature_end_past_sequence", message: message,
        recordIdentifier: "topo", featureType: "gene"
    )

    func viewModel(_ manifest: BundleManifest) -> DocumentSectionViewModel {
        let viewModel = DocumentSectionViewModel()
        viewModel.update(manifest: manifest, bundleURL: URL(fileURLWithPath: "/tmp/Topo.lungfishref"))
        return viewModel
    }

    /// The warning and its record and feature are in view in the Document tab, with no click.
    func testAReferenceBundlesWarningShowsInViewInItsDocumentTab() throws {
        let section = try DocumentSection(viewModel: viewModel(Self.manifest(warnings: [Self.warning]))).inspect()
        XCTAssertNoThrow(try section.find(text: "Import Warnings"))
        XCTAssertNoThrow(try section.find(text: Self.message))
        XCTAssertNoThrow(try section.find(text: "Record: topo • Feature: gene"))
    }

    /// The Copy text lists each warning's words and then its context line, in the order the rows show, as VoiceOver reads.
    func testCopyTextListsTheWarningsInTheOrderTheyShow() {
        let second = BundleWarning(category: "annotation.import", code: "feature_end_past_sequence", message: "2 more features.")
        let rows = ReferenceBundleWarningsSection(warnings: [Self.warning, second]).rows
        XCTAssertEqual(ReferenceBundleWarningsSection.copyText(rows), Self.message + "\nRecord: topo • Feature: gene\n\n2 more features.")
        XCTAssertEqual(rows.map(ReferenceBundleWarningsSection.spokenText),
                       [Self.message + " Record: topo • Feature: gene", "2 more features."])
    }

    /// A bundle with no warnings shows as before, with no warnings heading.
    func testABundleWithNoWarningsShowsNoWarningsHeading() throws {
        let section = try DocumentSection(viewModel: viewModel(Self.manifest(warnings: []))).inspect()
        XCTAssertThrowsError(try section.find(text: "Import Warnings"))
        XCTAssertNoThrow(try section.find(text: "Topo"))
    }

    /// VoiceOver reaches each warning as one element that reads its words, then its record and feature, in the order
    /// the row shows them, and that offers the copy commands of its context menu. The row is a static text, whose words
    /// VoiceOver reads from its value (SwiftUI puts a static text's label there), so the probe reads the label or else
    /// the value, as the other row tests do.
    func testAWarningIsOneVoiceOverElementThatReadsItsWordsAndOffersCopy() throws {
        let window = AccessibilityTreeProbe.host(DocumentSection(viewModel: viewModel(Self.manifest(warnings: [Self.warning]))))
        windows.append(window)
        func spoken(_ element: NSObject) -> String? {
            AccessibilityTreeProbe.label(element) ?? AccessibilityTreeProbe.value(element)
        }
        func rows() -> [NSObject] {
            AccessibilityTreeProbe.all(in: window).filter { spoken($0)?.contains("\"geneA\"") == true }
        }
        AccessibilityTreeProbe.waitUntil { !rows().isEmpty }
        let element = try XCTUnwrap(rows().first, "no element reads the warning; tree:\n" + AccessibilityTreeProbe.dump(window))
        XCTAssertEqual(rows().count, 1, "one element reads the warning; tree:\n" + AccessibilityTreeProbe.dump(window))
        XCTAssertEqual(AccessibilityTreeProbe.role(element), "AXStaticText")
        XCTAssertEqual(spoken(element), Self.message + " Record: topo • Feature: gene")
        let actions = Set(AccessibilityTreeProbe.customActionNames(element))
        XCTAssertTrue(actions.isSuperset(of: ["Copy Warning", "Copy All Warnings"]), "\(actions)")
    }
}
