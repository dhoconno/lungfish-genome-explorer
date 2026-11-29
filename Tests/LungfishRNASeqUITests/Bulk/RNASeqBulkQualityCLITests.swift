// RNASeqBulkQualityCLITests.swift - The bulk quality view shows what `lungfish-cli rnaseq quality` renders (LEAF-TESTS-NO-CLI)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// The test target links LungfishCLI, so the expected cells are the text `RNASeqQualitySubcommand.render()` gives for
// `--format tsv` with `--table samples` and `--table correlation`, and a change to the command's rendering fails here.

import AppKit
import LungfishTestSupport
import XCTest
@testable import LungfishCLI
@testable import LungfishRNASeqUI

final class RNASeqBulkQualityCLITests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = try TestTempDirectory.make(prefix: "rnaseq-bulk-quality-cli") }
    override func tearDownWithError() throws { TestTempDirectory.cleanup(root) }

    /// The cells of the command's TSV text, header first.
    private func rendered(_ url: URL, table: String) throws -> [[String]] {
        try RNASeqQualitySubcommand.parse([url.path, "--table", table, "--format", "tsv"]).render()
            .split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    @MainActor
    func testTheQualityViewsCellsEqualWhatTheQualityCommandRenders() async throws {
        let url = try RNASeqBulkFixtures.writeNamed(into: root)
        let controller = try await RNASeqBulkFixtures.show(url)
        let samples = try rendered(url, table: "samples")
        let correlation = try rendered(url, table: "correlation")
        XCTAssertEqual(samples.count, 4, "a header and the three samples")

        let quality = controller.qualityTable
        XCTAssertEqual(quality.tableColumns.map(\.headerToolTip), samples[0].map(Optional.some), "each column is named as the command names it")
        let shown = (0..<controller.numberOfRows(in: quality)).map { row in
            quality.tableColumns.map { column in
                (controller.tableView(quality, viewFor: column, row: row) as? NSTextField)?.stringValue ?? "<no field>"
            }
        }
        XCTAssertEqual(shown, Array(samples.dropFirst()), "each cell of the Quality tab is the command's cell")

        XCTAssertEqual(controller.correlationPlot.samples, Array(correlation[0].dropFirst()))
        XCTAssertEqual(controller.correlationPlot.cells, correlation.dropFirst().map { Array($0.dropFirst()) },
                       "each square of the plot is a cell of the command's correlation table")
    }
}
