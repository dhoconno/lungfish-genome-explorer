// SPDX-License-Identifier: MIT
import AppKit
import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishTestSupport

/// #43. Check the actual document, clip and header instead of only checking the parser's cache.
@MainActor
final class FASTQReadsDisplayTests: XCTestCase {
    private typealias Fixture = FASTQDatasetPreviewFixture

    func testCompactReadsDisplaysPairedGzipRowsBeforeAndAfterTabSwitch() async throws {
        let root = try TestTempDirectory.make(prefix: "FASTQReadsDisplay")
        defer { TestTempDirectory.cleanup(root) }
        let bases = String(repeating: "A", count: 251)
        let quality = String(repeating: "I", count: 251)
        let input = (1...600).map { pair in
            "@pair_\(pair)/1\n\(bases)\n+\n\(quality)\n@pair_\(pair)/2\n\(bases)\n+\n\(quality)\n"
        }.joined()
        let files = try Fixture.makeDataset(in: root, fastq: input)
        let dashboard = FASTQDatasetViewController()
        let container = FASTQDatasetContainerController(dashboard: dashboard)
        _ = container.view
        dashboard.configure(statistics: .empty, records: [], fastqURL: files.gzip, sourceURL: files.bundle)
        // A restored tab starts before the surface host gives it a frame.
        dashboard.showMiddleTab(1)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 813, height: 430),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentViewController = container
        window.setContentSize(NSSize(width: 813, height: 430))
        defer { window.close() }
        let loaded = await waitUntil(budget: .lookup) { dashboard.readPreviewLoaded }
        XCTAssertTrue(loaded, dashboard.readPreviewPlaceholder.stringValue)
        let scroll = try XCTUnwrap(dashboard.middleContentContainer.subviews.compactMap { $0 as? NSScrollView }.first)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        XCTAssertEqual(table.accessibilityIdentifier(), "fastq-read-preview-table")
        for attempt in 0...1 {
            if attempt == 1 {
                dashboard.showMiddleTab(0)
                XCTAssertTrue(scroll.isHidden)
                // A collapsed header on a hidden table must not persist on re-entry.
                table.headerView?.frame.size.height = 0
                dashboard.showMiddleTab(1)
            }
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertFalse(scroll.isHiddenOrHasHiddenAncestor)
            XCTAssertGreaterThan(scroll.contentSize.height, table.rowHeight)
            XCTAssertGreaterThan(table.visibleRect.width, 200)
            XCTAssertGreaterThan(try XCTUnwrap(table.headerView).visibleRect.height, 0)
            XCTAssertEqual(table.numberOfRows, 1_000)
            XCTAssertGreaterThan(table.rows(in: table.visibleRect).length, 1)
            guard table.numberOfRows == 1_000 else { return }
            for row in 0...1 {
                let cell = try XCTUnwrap(table.view(atColumn: 1, row: row, makeIfNecessary: true) as? NSTextField)
                XCTAssertEqual(cell.stringValue, "pair_1/\(row + 1)")
                XCTAssertGreaterThan(cell.visibleRect.width, 0)
            }
        }
    }

    func testChangingSourceWhileReadsIsVisibleReplacesOldRowsAndHandlesMissingData() async throws {
        let root = try TestTempDirectory.make(prefix: "FASTQReadsSwitch")
        defer { TestTempDirectory.cleanup(root) }
        let files = try Fixture.makeDataset(in: root)
        let dashboard = FASTQDatasetViewController()
        _ = dashboard.view
        dashboard.configure(statistics: .empty, records: [], fastqURL: files.gzip)
        dashboard.showMiddleTab(1)
        let loaded = await waitUntil(budget: .lookup) { dashboard.readPreviewLoaded }
        XCTAssertTrue(loaded)
        dashboard.configure(statistics: .empty, records: [], fastqURL: nil)
        XCTAssertFalse(dashboard.readPreviewPlaceholder.isHidden)
        XCTAssertTrue(dashboard.readPreviewRecords.isEmpty)
        dashboard.configure(statistics: .empty, records: [], fastqURL: files.plain)
        let restored = await waitUntil(budget: .lookup) { dashboard.readPreviewLoaded }
        XCTAssertTrue(restored)
        XCTAssertTrue(dashboard.readPreviewPlaceholder.isHidden)
    }

    func testInterruptedLoadsResumeAndDoNotClearTheNextRequest() async throws {
        let root = try TestTempDirectory.make(prefix: "FASTQReadsResume")
        defer { TestTempDirectory.cleanup(root) }
        let files = try Fixture.makeDataset(in: root)
        let dashboard = FASTQDatasetViewController()
        _ = dashboard.view
        dashboard.configure(statistics: .empty, records: [], fastqURL: files.gzip)
        let spinner = try XCTUnwrap(dashboard.middleContentContainer.subviews.compactMap { $0 as? NSProgressIndicator }.first)
        let scroll = try XCTUnwrap(dashboard.middleContentContainer.subviews.compactMap { $0 as? NSScrollView }.first)
        // Do not yield the main actor until the replacement has started.
        dashboard.showMiddleTab(1)
        XCTAssertFalse(spinner.isHidden)
        XCTAssertTrue(scroll.isHidden)
        dashboard.showMiddleTab(0)
        XCTAssertTrue(spinner.isHidden)
        dashboard.showMiddleTab(1)
        dashboard.viewWillDisappear()
        dashboard.viewDidAppear()
        XCTAssertFalse(spinner.isHidden)
        let loaded = await waitUntil(budget: .lookup) { dashboard.readPreviewLoaded }
        XCTAssertTrue(loaded)
        XCTAssertTrue(spinner.isHidden)
        XCTAssertFalse(scroll.isHidden)
        XCTAssertFalse(dashboard.readPreviewRecords.isEmpty)
    }
}
