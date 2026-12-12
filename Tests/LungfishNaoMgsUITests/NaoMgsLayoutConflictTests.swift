// NaoMgsLayoutConflictTests.swift - Opening a NAO-MGS result raises no Auto Layout conflict
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Lane UNITFIX. The unit tier on 6da472412 lost six NAO-MGS cases, and every NAO-MGS test process running beside
// them stalled for 14 minutes and was let go in the same second. Each NAO-MGS view raised "Conflicting constraints
// detected" on its first layout, while the detail pane was still 0 pt wide: the hidden multi-selection placeholder
// held its centred stack 16 pt in from each edge of that pane with required constraints. XCTest records every such
// report as a runtime issue and looks up the source line of its call stack on the main thread, and that lookup asks
// Spotlight (mds) for debug symbols. With Spotlight busy, every process waited on it, and the waits of the cases that
// failed ran out while their main threads were held. A view that raises no conflict makes no lookup.

import os
import AppKit
import XCTest
import LungfishIO
import LungfishTestSupport
@testable import LungfishNaoMgsUI

@MainActor
final class NaoMgsLayoutConflictTests: XCTestCase {
    private static let checkBudget = WaitBudget.lookup

    /// The "Conflicting constraints" issues XCTest recorded during the test.
    private nonisolated let recordedConstraintConflicts = OSAllocatedUnfairLock<[String]>(initialState: [])

    /// XCTest records an Auto Layout conflict as a warning, which never fails a test. Recording it as an error fails
    /// the test that caused it, even when XCTest delivers the issue after the test's own assertion.
    nonisolated override func record(_ issue: XCTIssue) {
        let description = issue.compactDescription
        guard description.contains("Conflicting constraints")
            || description.contains("Unable to simultaneously satisfy constraints") else {
            super.record(issue)
            return
        }
        recordedConstraintConflicts.withLock { $0.append(description) }
        var failure = issue
        failure.severity = .error
        super.record(failure)
    }

    /// Opens a one-sample result in a window as the NAO-MGS view tests do, lets it lay out and selects a taxon. No
    /// step may leave AppKit a constraint to break.
    func testOpeningAResultAndSelectingATaxonRaisesNoConstraintConflict() async throws {
        let folder = try NaoMgsResultFolder.make(name: "layout-conflict")
        defer { NaoMgsResultFolder.remove(folder) }
        let hits = [
            NaoMgsResultViewControllerSmokeTests.makeNaoMgsHit(
                sample: "sample-A", seqId: "read-one", taxId: 111, subjectSeqId: "NC_ONE00001.1", subjectTitle: "First virus"
            ),
            NaoMgsResultViewControllerSmokeTests.makeNaoMgsHit(
                sample: "sample-A", seqId: "read-two", taxId: 222, subjectSeqId: "NC_TWO00002.1", subjectTitle: "Second virus"
            ),
        ]
        let database = try NaoMgsDatabase.create(at: folder.appendingPathComponent("hits.sqlite"), hits: hits)
        let manifest = NaoMgsManifest(
            sampleName: "sample-A", sourceFilePath: "/tmp/naomgs.tsv", hitCount: 2, taxonCount: 2,
            topTaxon: "First virus", topTaxonId: 111
        )

        let controller = NaoMgsResultViewController()
        isolateLayouts(controller)
        controller.view.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        let window = NSWindow(contentRect: controller.view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = controller.view
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }
        controller.configure(database: database, manifest: manifest, bundleURL: folder)
        let table = controller.testTaxonomyTableView
        XCTAssertTrue(
            waitUntilOnRunLoop(budget: Self.checkBudget) { table.numberOfRows >= 2 },
            "the taxonomy table lists the two taxa"
        )
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        controller.view.layoutSubtreeIfNeeded()

        // XCTest records a runtime issue on the main thread after the call that raised it, so let the work queued
        // during the layout run before reading the record.
        let drained = OSAllocatedUnfairLock(initialState: false)
        DispatchQueue.main.async { drained.withLock { $0 = true } }
        let mainQueueDrained = await waitUntil(budget: Self.checkBudget) { drained.withLock { $0 } }
        XCTAssertTrue(mainQueueDrained, "the main queue drains after the layout")

        XCTAssertEqual(
            recordedConstraintConflicts.withLock { $0 },
            [],
            "opening a NAO-MGS result must not leave AppKit any constraint to break"
        )
    }
}
