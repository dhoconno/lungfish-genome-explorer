// SPDX-License-Identifier: MIT
import Foundation
import LungfishIO
@testable import LungfishPangenomeUI
import XCTest

final class FamilyGuidanceTests: XCTestCase {
    @MainActor
    func testPinningChangesOrderAndPinnedOnlyChangesKnownResults() async throws {
        let table = try GeneMatrix(data: Data("""
        Gene\tNorth 1\tNorth 3\tSouth 3
        rpoB\t1\t1\tNA
        pilA\t1\t1\t0
        unknown\tNA\t.\t
        """.utf8))
        var state = PanDocument.Session()
        state.threshold = 75
        state.pinned = [1, 2]
        let full = try FamilyQuery(state).filter(table)
        XCTAssertEqual(full.columns, [1, 2, 0])
        XCTAssertEqual(full.rows.map(\.callable), [2, 3, 0])
        state.pinnedOnly = true
        let query = FamilyQuery(state)
        let filtered = try query.filter(table)
        XCTAssertEqual(filtered.columns, [1, 2])
        XCTAssertEqual(filtered.rows.map(\.callable), [1, 2, 0])
        XCTAssertEqual(filtered.core, 1)
        let inspected = await FamilyInspection(id: 0, query: query).load(table)
        let selected = try XCTUnwrap(inspected)
        XCTAssertEqual(selected.total, 2)
        XCTAssertEqual(selected.row.present, 1)
        XCTAssertEqual(selected.row.frequency, 1)
        XCTAssertEqual(selected.missing, ["South 3"])
        let unknown = await FamilyInspection(id: 2, query: query).load(table)
        XCTAssertEqual(unknown?.missing, ["North 3", "South 3"])
        XCTAssertEqual(unknown?.row.core(at: 1), false)
        state.sample = "South"
        let south = await FamilyInspection(id: 0, query: FamilyQuery(state)).load(table)
        XCTAssertEqual(south?.row.callable, 0)
        XCTAssertEqual(south?.total, 1)
    }
}
