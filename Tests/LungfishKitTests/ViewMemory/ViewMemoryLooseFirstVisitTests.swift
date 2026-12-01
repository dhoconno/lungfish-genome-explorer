// ViewMemoryLooseFirstVisitTests.swift - A loose file's first visit of a run has its key (VS-LOOSE-FIRST-VISIT)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane X8-3 of backlog zero wave 2. In a run where no project was read, the first key request for a file outside any
// project started the read of the loose folder and got no key, so the Inspector and the other viewports restored
// nothing at that first visit. The store reads the loose folder when it is made, on its writer queue, so the first
// request of a visit finds it read. A request that comes before that read ends still starts one, as before.

import Foundation
import XCTest
@testable import LungfishKit

final class ViewMemoryLooseFirstVisitTests: XCTestCase {
    func testTheFirstVisitOfALooseFileInARunWithNoProjectReadHasItsKeyAndItsKeptView() throws {
        let fixture = try ViewMemoryFixture()
        defer { fixture.cleanup() }
        let loose = fixture.base.appendingPathComponent("loose.fasta")
        try Data(">a\nACGT\n".utf8).write(to: loose)
        let item = ViewMemoryItem.read(at: loose)
        XCTAssertNil(item.projectRoot, "the file is outside any project")

        // An earlier run kept the file's view.
        let earlier = ViewMemoryStore(root: fixture.storeRoot)
        earlier.loadLoose()
        let earlierKey = try XCTUnwrap(earlier.key(for: item))
        earlier.keep(
            ViewMemoryTestView(filter: "kept", selection: ["a"]), startingView: ViewMemoryTestView(), for: earlierKey,
            dataKey: nil, folder: item.folder)
        earlier.flushSynchronously()

        // This run's store, made at the launch. No project is read and no caller asks for the loose folder first.
        // The writer queue ends every read the store started on its own, then the first visit asks for its key.
        let store = ViewMemoryStore(root: fixture.storeRoot)
        store.flushSynchronously()
        let key = store.key(for: item)
        XCTAssertNotNil(key, "the first visit of the loose file has no key, so it restores nothing")
        guard let key, case .view(let kept, _, _) = store.restorable(ViewMemoryTestView.self, for: key, folder: item.folder)
        else { return XCTFail("the first visit found no kept view for the loose file") }
        XCTAssertEqual(kept.filter, "kept")
        XCTAssertEqual(kept.selection, ["a"])
    }
}
