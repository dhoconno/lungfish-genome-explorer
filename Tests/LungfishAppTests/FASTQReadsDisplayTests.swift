// SPDX-License-Identifier: MIT
import AppKit
import CoreText
import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishKit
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

extension FASTQReadsDisplayTests {
    /// Check the laid-out native preview. Screen accessibility belongs to the visible app walk.
    func testShortReadsShowAllFiveFieldsAndRouteTheirCenters() async throws {
        let root = try TestTempDirectory.make(prefix: "FASTQShortReads")
        defer { TestTempDirectory.cleanup(root) }
        let stats = FASTQDatasetStatistics(
            readCount: 1, baseCount: 4, meanReadLength: 4, minReadLength: 4, maxReadLength: 4,
            medianReadLength: 4, n50ReadLength: 4, meanQuality: 40, q20Percentage: 100, q30Percentage: 100,
            gcContent: 0, readLengthHistogram: [4: 1], qualityScoreHistogram: [40: 4], perPositionQuality: []
        )
        for (leaf, name, bases) in [("B.fastq", "S1", "AAAA"), ("A.fastq", "S2", "TTTT")] {
            let file = root.appendingPathComponent(leaf)
            try Data("@\(name)\n\(bases)\n+\nIIII\n".utf8).write(to: file, options: .withoutOverwriting)
            let dashboard = FASTQDatasetViewController()
            let surface = FASTQDatasetSurface(viewer: nil)
            var gate = AsyncRequestGate<SurfaceRequest>()
            let input = FASTQDatasetSurface.Input(
                dashboard: dashboard, statistics: stats, records: [], fastqURL: file,
                sourceURL: file, derivativeManifest: nil
            )
            try await surface.load(input: input, token: gate.begin(identity: SurfaceRequest(kind: surface.surfaceKind)))
            let size = NSSize(width: 861, height: 430)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("")
            defer { window.close() }
            window.contentViewController = try XCTUnwrap(surface.container)
            window.setContentSize(size)
            let host = try XCTUnwrap(window.contentView)
            host.layoutSubtreeIfNeeded()
            dashboard.showMiddleTab(1)
            let loaded = await waitUntil(budget: .lookup) { dashboard.readPreviewLoaded }
            guard loaded else { return XCTFail("No preview for \(name)") }
            host.layoutSubtreeIfNeeded()
            let scrolls = dashboard.middleContentContainer.subviews.compactMap { $0 as? NSScrollView }
            XCTAssertEqual(scrolls.count, 1)
            let scroll = try XCTUnwrap(scrolls.first)
            let table = try XCTUnwrap(scroll.documentView as? NSTableView)
            table.layoutSubtreeIfNeeded()
            XCTAssertTrue(table.window === window && table.isFlipped && !table.isHiddenOrHasHiddenAncestor)
            try checkShortRead(["1", name, "4", "40.0", bases], in: table, host: host)
        }
    }

    private func checkShortRead(_ values: [String], in table: NSTableView, host: NSView) throws {
        let ids = ["rp_index", "rp_readID", "rp_length", "rp_meanQ", "rp_sequence"]
        guard table.numberOfRows == 1, table.tableColumns.map({ $0.identifier.rawValue }) == ids else {
            return XCTFail("Expected one read and five columns in order")
        }
        XCTAssertEqual(table.tableColumns.map(\.title), ["#", "Read ID", "Length", "Mean Q", "Sequence"])
        let header = try XCTUnwrap(table.headerView)
        XCTAssertFalse(header.isHiddenOrHasHiddenAncestor)
        let head = table.convert(header.visibleRect, from: header)
        let row = table.rect(ofRow: 0)
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let clip = scroll.contentView.documentVisibleRect.intersection(table.visibleRect)
        let rowView = try XCTUnwrap(table.rowView(atRow: 0, makeIfNecessary: false))
        XCTAssertTrue(!row.isEmpty && clip.contains(row) && !head.isEmpty && head.maxY <= row.minY)
        var edge = row.minX
        for i in ids.indices {
            let context = "\(values[1]) / \(ids[i])"
            let slot = table.frameOfCell(atColumn: i, row: 0)
            let point = NSPoint(x: slot.midX, y: slot.midY)
            let heading = table.convert(header.headerRect(ofColumn: i), from: header).intersection(head)
            XCTAssertTrue(!heading.isEmpty && heading.minX <= point.x && point.x < heading.maxX)
            XCTAssertTrue(!slot.isEmpty && row.contains(slot) && slot.minX >= edge
                          && table.rect(ofColumn: i).contains(slot))
            edge = slot.maxX
            let field = try XCTUnwrap(table.view(atColumn: i, row: 0, makeIfNecessary: false) as? NSTextField)
            XCTAssertTrue(field.isDescendant(of: rowView) && !field.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(field.stringValue, values[i], context)
            let frame = table.convert(field.bounds, from: field)
            let visible = table.convert(field.visibleRect, from: field).intersection(clip)
            XCTAssertTrue(slot.contains(frame) && visible.contains(frame) && frame.contains(point), context)

            // Passive labels can route mouse events to their owning row or table.
            XCTAssertEqual(table.row(at: point), 0, context)
            XCTAssertEqual(table.column(at: point), i, context)
            let hit = host.hitTest(table.convert(point, to: host.superview))
            XCTAssertTrue(hit === field || hit === rowView || hit === table, context)
            try checkShortLine(field, table: table, frame: frame, right: [0, 2, 3].contains(i), context: context)
        }
    }

    private func checkShortLine(
        _ field: NSTextField, table: NSTableView, frame: NSRect, right: Bool, context: String
    ) throws {
        let cell = try XCTUnwrap(field.cell as? NSTextFieldCell)
        let drawing = table.convert(cell.drawingRect(forBounds: field.bounds), from: field)
        let title = table.convert(cell.titleRect(forBounds: field.bounds), from: field)
        XCTAssertTrue(right ? field.alignment == .right : (field.alignment == .natural || field.alignment == .left))
        // Project the complete ASCII line at the field's native baseline in flipped table coordinates.
        let text = NSAttributedString(string: field.stringValue, attributes: [.font: try XCTUnwrap(field.font)])
        let line = CTLineCreateWithAttributedString(text as CFAttributedString)
        let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let ink = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        let baseline = frame.minY + field.firstBaselineOffsetFromTop
        let start = right ? title.maxX - advance : title.minX
        let glyphs = NSRect(x: start + ink.minX, y: baseline - ink.maxY, width: ink.width, height: ink.height)
        XCTAssertEqual(CTLineGetGlyphCount(line), text.length)
        XCTAssertTrue(frame.minY < baseline && baseline <= frame.maxY)
        XCTAssertTrue(advance > 0 && advance <= title.width && advance <= drawing.width, context)
        XCTAssertTrue(!ink.isEmpty && frame.contains(glyphs) && title.contains(glyphs)
                      && drawing.contains(glyphs), context)
    }
}
