// RNASeqReferenceRowsAtOnceTests.swift - The catalog is visible before Download is available.
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishApp
import LungfishKitTestSupport
import LungfishTestSupport
@testable import LungfishWorkflow

@MainActor
final class RNASeqReferenceRowsAtOnceTests: XCTestCase {
    private actor Gate {
        private var waiter: CheckedContinuation<Void, Never>?
        private var isOpen = false
        var waiting: Bool { waiter != nil }

        // Hold the first tool check. A newer refresh can finish before it.
        func toolsMissing() async -> Bool {
            guard !isOpen, waiter == nil else { return false }
            await withCheckedContinuation { waiter = $0 }
            return true
        }

        func open() {
            isOpen = true
            waiter?.resume()
            waiter = nil
        }
    }

    func testTheRowsExistFromTheCatalogBeforeTheLoadFinishes() async {
        let gate = Gate()
        let reporter = RecordingOperationReporter()
        let model = RNASeqReferenceCatalogModel(
            reporter: reporter,
            storageRoot: { URL(fileURLWithPath: "/nonexistent-root") },
            launch: { _, _, _, _ in XCTFail("A pending check allowed a download") },
            toolsCheck: { await gate.toolsMissing() },
            systemRAMBytes: .max
        )
        XCTAssertTrue(model.isChecking)
        XCTAssertFalse(model.rows.contains { model.canDownload($0) })
        let load = Task { await model.refresh() }
        let waiting = await waitUntil { await gate.waiting }
        XCTAssertTrue(waiting)

        XCTAssertFalse(model.entries.isEmpty)
        XCTAssertEqual(model.rows.map(\.id), model.entries.map(\.id), "the section was empty while the load ran")
        XCTAssertTrue(model.isChecking)
        XCTAssertFalse(model.rows.contains { model.canDownload($0) })
        XCTAssertEqual(model.rows.map(\.state), Array(repeating: .notInstalled, count: model.entries.count))
        XCTAssertNil(model.install("human/gencode-50"))
        XCTAssertTrue(reporter.items.isEmpty)

        await gate.open()
        await load.value
        XCTAssertFalse(model.isChecking)
        XCTAssertTrue(model.toolsMissing)
        XCTAssertEqual(model.rows.map(\.id), model.entries.map(\.id), "the load kept every row")
    }

    func testAnOlderToolCheckCannotReplaceTheNewerResult() async {
        let gate = Gate()
        let model = RNASeqReferenceCatalogModel(
            reporter: RecordingOperationReporter(),
            storageRoot: { URL(fileURLWithPath: "/nonexistent-root") },
            toolsCheck: { await gate.toolsMissing() },
            systemRAMBytes: .max
        )
        let older = Task { await model.refresh() }
        let waiting = await waitUntil { await gate.waiting }
        XCTAssertTrue(waiting)
        await model.refresh()
        XCTAssertTrue(model.rows.allSatisfy { model.canDownload($0) })
        await gate.open()
        await older.value
        XCTAssertFalse(model.toolsMissing)
        XCTAssertTrue(model.rows.allSatisfy { model.canDownload($0) })
    }

    func testStorageMovesRequireANewCheckBeforeDownload() async {
        let gate = Gate()
        let reporter = RecordingOperationReporter()
        var root = URL(fileURLWithPath: "/nonexistent-first")
        let model = RNASeqReferenceCatalogModel(
            reporter: reporter,
            storageRoot: { root },
            launch: { _, _, _, _ in XCTFail("An unchecked root allowed a download") },
            toolsCheck: { await gate.toolsMissing() },
            systemRAMBytes: .max
        )
        let load = Task { await model.refresh() }
        let waiting = await waitUntil { await gate.waiting }
        XCTAssertTrue(waiting)
        root = URL(fileURLWithPath: "/nonexistent-second")
        await gate.open()
        await load.value
        XCTAssertTrue(model.rows.allSatisfy { model.canDownload($0) })

        root = URL(fileURLWithPath: "/nonexistent-third")
        XCTAssertNil(model.install("human/gencode-50"))
        XCTAssertTrue(model.isChecking)
        XCTAssertTrue(reporter.items.isEmpty)
        let checked = await LungfishTestSupport.waitUntil { !model.isChecking }
        XCTAssertTrue(checked)
        XCTAssertTrue(model.rows.allSatisfy { model.canDownload($0) })
    }
}
