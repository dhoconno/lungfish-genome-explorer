// RNASeqReferenceRowsAtOnceTests.swift - RNASEQ-ROWS-LOAD-LATE (X10-4, tsv:287)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishKitTestSupport
@testable import LungfishWorkflow

/// The RNA-seq reference rows are drawn from the catalog at once, and each row's installed state is filled when the load
/// finishes. The tool check is held open here, so the load is still running when the rows are read.
@MainActor
final class RNASeqReferenceRowsAtOnceTests: XCTestCase {
    private actor Gate {
        private var waiter: CheckedContinuation<Void, Never>?
        private var isOpen = false
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiter = $0 }
        }
        func open() {
            isOpen = true
            waiter?.resume()
            waiter = nil
        }
    }

    func testTheRowsExistFromTheCatalogBeforeTheLoadFinishes() async {
        let gate = Gate()
        let model = RNASeqReferenceCatalogModel(
            reporter: RecordingOperationReporter(),
            storageRoot: { URL(fileURLWithPath: "/nonexistent-root") },
            toolsCheck: { await gate.wait(); return false }
        )
        let load = Task { await model.refresh() }
        await Task.yield()

        XCTAssertFalse(model.entries.isEmpty)
        XCTAssertEqual(model.rows.map(\.id), model.entries.map(\.id), "the section was empty while the load ran")
        XCTAssertEqual(model.rows.map(\.state), Array(repeating: .notInstalled, count: model.entries.count))

        await gate.open()
        await load.value
        XCTAssertEqual(model.rows.map(\.id), model.entries.map(\.id), "the load kept every row")
    }
}
