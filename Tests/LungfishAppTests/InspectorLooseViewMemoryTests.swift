// InspectorLooseViewMemoryTests.swift - The Inspector's kept tab of a file outside any project comes back with no read
// of its own (INSP-READ-NEVER-LOADS-LOOSE-STORE)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import XCTest
@testable import LungfishApp
@testable import LungfishKit
import LungfishTestSupport

@MainActor
final class InspectorLooseViewMemoryTests: XCTestCase {
    func testTheKeptTabOfALooseFileComesBackWithNoLooseReadOfTheInspectorsOwn() async throws {
        let base = try TestTempDirectory.make(prefix: "inspector-loose")
        defer { TestTempDirectory.cleanup(base) }
        let storeRoot = base.appendingPathComponent("ViewMemory", isDirectory: true)
        let loose = base.appendingPathComponent("reads.fastq")
        try Data("@r1\nACGT\n+\nIIII\n".utf8).write(to: loose)
        let item = InspectorViewMemoryVisit.inspectorItem(of: ViewMemoryItem.read(at: loose))
        XCTAssertNil(item.projectRoot, "the file is outside any project")
        do {
            // A run before kept the Provenance tab for the file.
            let earlier = ViewMemoryStore(root: storeRoot)
            earlier.loadLoose()
            let key = try XCTUnwrap(earlier.key(for: item))
            earlier.keep(
                InspectorViewMemory(tab: InspectorTab.provenance.rawValue), startingView: .start, for: key, dataKey: nil,
                folder: item.folder)
            earlier.flushSynchronously()
        }

        // A fresh store, as at a launch, that no viewer and no other caller asks to read the loose folder.
        let store = ViewMemoryStore(root: storeRoot)
        let model = InspectorViewModel()
        model.beginViewMemoryVisit(for: loose, store: store)
        let firstRead = await waitUntil(budget: .lookup) { model.viewMemoryVisit?.read == true }
        XCTAssertTrue(firstRead, "the first visit's read did not land")
        store.flushSynchronously()

        // The person leaves the file and opens it again.
        model.beginViewMemoryVisit(for: nil, store: store)
        model.beginViewMemoryVisit(for: loose, store: store)
        let secondRead = await waitUntil(budget: .lookup) { model.viewMemoryVisit?.read == true }
        XCTAssertTrue(secondRead, "the second visit's read did not land")
        XCTAssertEqual(model.personTab, .provenance, "the kept tab of the loose file")
    }
}
