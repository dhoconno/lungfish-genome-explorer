// ViewMemoryLooseReadTests.swift - The store reads the items outside any project itself (VS-LOOSE-READ)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// No caller reads the loose folder for the store: the store reads it itself on its writer queue when it is made,
// and the first project read of a launch reads it with the project.

import Foundation
import LungfishTestSupport
import XCTest
@testable import LungfishKit

final class ViewMemoryLooseReadTests: XCTestCase {
    private let start = ViewMemoryTestView()
    private let changed = ViewMemoryTestView(filter: "Salmo", selection: ["read-7"])

    /// A loose FASTQ beside the project, with its key and the record a run before kept for it on disk.
    private func keptLooseItem(in fixture: ViewMemoryFixture) throws -> (ViewMemoryItem, ViewMemoryKey) {
        let loose = fixture.base.appendingPathComponent("reads.fastq")
        try Data("@r1\nACGT\n+\nIIII\n".utf8).write(to: loose)
        let item = ViewMemoryItem.read(at: loose)
        XCTAssertNil(item.projectRoot, "the file is outside any project")
        let earlier = fixture.store()
        earlier.loadLoose()
        let key = try XCTUnwrap(earlier.key(for: item))
        earlier.keep(changed, startingView: start, for: key, dataKey: nil, folder: item.folder)
        earlier.flushSynchronously()
        return (item, key)
    }

    func testALooseItemIsReadInTheBackgroundWhenTheStoreIsMade() throws {
        let fixture = try ViewMemoryFixture()
        defer { fixture.cleanup() }
        let (item, key) = try keptLooseItem(in: fixture)

        // A fresh store, as at a launch, that no caller asks to read the loose folder. It reads it itself when it is made.
        let fresh = fixture.store()
        fresh.flushSynchronously()
        XCTAssertEqual(fresh.key(for: item), key, "the store read the loose folder on its writer queue when it was made")
        guard case .view(let view, _, _) = fresh.restorable(ViewMemoryTestView.self, for: key, folder: item.folder) else {
            return XCTFail("the loose item's kept view was not read")
        }
        XCTAssertEqual(view, changed)
    }

    func testTheFirstProjectReadOfALaunchReadsTheLooseFolderToo() throws {
        let fixture = try ViewMemoryFixture()
        defer { fixture.cleanup() }
        let (item, key) = try keptLooseItem(in: fixture)

        // The project open reads the project off the main actor, and the launch reads the loose folder with it, so a
        // loose file's first visit of the run has its key.
        let launched = fixture.store()
        launched.loadProject(at: fixture.project)
        XCTAssertEqual(launched.key(for: item), key, "the launch read the loose folder with the first project")
    }
}
