// FASTQReadPreviewMeanQTooltipTests.swift - The read table's blank Mean Q cell says why it is blank
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import AppKit
@testable import LungfishApp
@testable import LungfishIO
@testable import LungfishWorkflow
import LungfishTestSupport

/// Reads built from sequence counts carry a written Q40 that no instrument measured, so their Mean Q cell in the read
/// table shows no number (QUALITY-BIO ruling F3). The blank cell had no word while the cards say "No quality scores",
/// so its tooltip says why it is blank (READ-TABLE-BLANK-MEANQ, ruling BIO-QUALITY Q2).
@MainActor
final class FASTQReadPreviewMeanQTooltipTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = try TestTempDirectory.make(prefix: "read-preview-meanq-tooltip")
    }

    override func tearDown() {
        TestTempDirectory.cleanup(root)
    }

    func testTheBlankMeanQCellOfCountedReadsSaysTheyWereBuiltFromSequenceCounts() async throws {
        let bundle = try await FluidigmSampleBundleFixture.materialize(
            outputDirectory: root.appendingPathComponent("fluidigm", isDirectory: true),
            workDirectory: root.appendingPathComponent("work-fluidigm", isDirectory: true)
        )
        let reads = try XCTUnwrap(FASTQBundle.resolvePrimaryFASTQURL(for: bundle))
        let controller = try await FASTQDatasetPreviewFixture.readPreview(of: reads)
        XCTAssertFalse(controller.readPreviewRecords.isEmpty, "the bundle's reads are previewed")

        let cell = try XCTUnwrap(Self.meanQCell(of: controller, row: 0), "the Mean Q cell of row 1")
        XCTAssertEqual(cell.stringValue, "", "no number")
        XCTAssertEqual(cell.toolTip, "No measured quality: these reads were built from sequence counts.")
    }

    func testAMeasuredReadsMeanQCellKeepsItsNumberAndNoTooltip() async throws {
        let dataset = try FASTQDatasetPreviewFixture.makeDataset(in: root)
        let controller = try await FASTQDatasetPreviewFixture.readPreview(of: dataset.plain)

        let cell = try XCTUnwrap(Self.meanQCell(of: controller, row: 0), "the Mean Q cell of row 1")
        XCTAssertFalse(cell.stringValue.isEmpty, "a measured read shows its Mean Q")
        XCTAssertNil(cell.toolTip)
    }

    /// The cell the read table's delegate makes for the Mean Q column of `row`.
    private static func meanQCell(of controller: FASTQDatasetViewController, row: Int) -> NSTextField? {
        let columnID = "rp_meanQ"
        for table in tables(in: controller.view) {
            guard let column = table.tableColumns.first(where: { $0.identifier.rawValue == columnID }) else { continue }
            return controller.tableView(table, viewFor: column, row: row) as? NSTextField
        }
        return nil
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        var found: [NSTableView] = []
        for subview in view.subviews {
            if let table = subview as? NSTableView { found.append(table) }
            found += tables(in: subview)
        }
        return found
    }
}
