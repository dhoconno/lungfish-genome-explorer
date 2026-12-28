// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
import LungfishIO
import LungfishOperations
import LungfishTestSupport
import LungfishWorkflow

@MainActor
final class AnnotationDrawerRelatedIdentityTests: XCTestCase {
    private let gene = "chr1\t100\t500\tAlpha\t0\t+\t100\t500\t0\t1\t400\t0\tgene\tID=g"
    private let exon = "chr1\t160\t220\tPart\t0\t+\t160\t220\t0\t1\t60\t0\texon\tParent=g"

    func testDistantOtherTrackReusesTheGeneRowNumber() throws {
        let other = "chr1\t700\t800\tOther\t0\t+\t700\t800\t0\t1\t100\t0\tgene\tID=b"
        try check([[gene, exon], [other]], target: 100, expected: ["0:100", "0:160"])
    }

    func testPartlyOverlappingOtherTrackIsNotTheSameDatabaseRow() throws {
        let other = "chr1\t450\t600\tOverlap\t0\t+\t450\t600\t0\t1\t150\t0\texon\tParent=b"
        try check([[gene, exon], [other]], target: 100, expected: ["0:100", "0:160"])
    }

    func testDistantSameNameInOneTrackIsExcluded() throws {
        let other = "chr1\t700\t800\tAlpha\t0\t+\t700\t800\t0\t1\t100\t0\tgene\tID=other"
        try check([[gene, exon, other]], target: 100, expected: ["0:100", "0:160"])
    }

    func testCodingRowStillSelectsItsGeneAndExon() throws {
        let cds = "chr1\t180\t210\tCoding\t0\t+\t180\t210\t0\t1\t30\t0\tCDS\tParent=g"
        try check([[gene, exon, cds]], target: 180, expected: ["0:100", "0:160", "0:180"])
    }

    func testGenuineRelatedRowInAnotherTrackRemainsSelectable() throws {
        try check([[gene], [exon]], target: 100, expected: ["0:100", "1:160"])
    }

    // Expected sites are fixture track and BED start, independent of display order and database IDs.
    private func check(_ tracks: [[String]], target: Int, expected: Set<String>) throws {
        let root = try TestTempDirectory.make()
        defer { TestTempDirectory.cleanup(root) }
        var handles: [(trackId: String, name: String, db: AnnotationDatabase)] = []
        for (number, rows) in tracks.enumerated() {
            let bed = root.appendingPathComponent("track-\(number).bed")
            let db = root.appendingPathComponent("track-\(number).db")
            try (rows.joined(separator: "\n") + "\n").write(to: bed, atomically: true, encoding: .utf8)
            _ = try AnnotationDatabase.createFromBED(bedURL: bed, outputURL: db)
            handles.append((String(number), "Track \(number)", try AnnotationDatabase(url: db)))
        }
        _ = NSApplication.shared
        let drawer = AnnotationTableDrawerView(frame: .zero)
        drawer.setAllowedChromosomes(["chr1"])
        drawer.setSearchIndex(AnnotationSearchIndex(referenceTracks: handles))
        let rows = drawer.displayedAnnotations
        XCTAssertEqual(rows.count, tracks.flatMap { $0 }.count)
        let index = try XCTUnwrap(rows.firstIndex { $0.trackId == "0" && $0.start == target })
        let seed = rows[index]
        let seedID = try XCTUnwrap(seed.annotationRowId)
        if tracks.count == 2 {
            let peer = try XCTUnwrap(rows.first { $0.trackId == "1" })
            XCTAssertEqual(try XCTUnwrap(peer.annotationRowId), seedID)
        }
        if let duplicate = rows.first(where: { $0.trackId == "0" && $0.start == 700 }) {
            XCTAssertEqual(duplicate.name, seed.name)
            XCTAssertNotEqual(try XCTUnwrap(duplicate.annotationRowId), seedID)
        }
        let wanted = rows.filter { expected.contains("\($0.trackId):\($0.start)") }
        XCTAssertEqual(wanted.count, expected.count)
        let expectedIDs = try wanted.map { row -> String in
            let id = try XCTUnwrap(row.annotationRowId)
            return "\(row.trackId):\(id)"
        }

        drawer.tableView.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        let menu = NSMenu()
        drawer.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(menu.item(withTitle: "Select Related Gene Features"))
        XCTAssertTrue(item.isEnabled)
        XCTAssertEqual(item.action, #selector(AnnotationTableDrawerView.selectRelatedGeneFeaturesAction(_:)))
        XCTAssertEqual((item.representedObject as? AnnotationSearchResult)?.id, seed.id)
        drawer.selectRelatedGeneFeaturesAction(item)

        XCTAssertEqual(drawer.selectedAnnotationResults().map(\.id), wanted.map(\.id))
        let pending = try drawer.captureAnnotationTableExport(scope: .selected)
        let snapshot = try pending.collect { false }
        XCTAssertEqual(snapshot.rowIdentities, expectedIDs)
        XCTAssertEqual(snapshot.table.rows.count, expected.count)

        // Only inspect menu state. Never send Edit or Delete, open a panel or write an export.
        drawer.menuNeedsUpdate(menu)
        let edit = try XCTUnwrap(menu.item(withTitle: "Edit Annotation\u{2026}"))
        XCTAssertFalse(edit.isEnabled)
        let delete = try XCTUnwrap(menu.item(withTitle: "Delete \(expected.count) Selected Annotations\u{2026}"))
        XCTAssertEqual(delete.isEnabled, Set(wanted.map(\.trackId)).count == 1)
    }
}
