// OperationCenterLogCapTests.swift - Bounded operation log history
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport

/// `OperationCenter.Item.logEntries` used to grow without a cap
/// through `log`/`updateWithLog`, and 132 production call sites append to it,
/// some carrying full tool stderr. These tests pin the retention cap added to
/// stop that unbounded growth.
@MainActor
final class OperationCenterLogCapTests: XCTestCase {
    private var center: OperationCenter!

    override func setUp() {
        super.setUp()
        center = OperationCenter()
    }

    override func tearDown() {
        center = nil
        super.tearDown()
    }

    func testTenThousandLogCallsLeaveAtMostTheRetentionCap() {
        let id = center.begin(title: "Long Op", detail: "starting", operationType: .download, cliCommand: nil).rowID

        for index in 0..<10_000 {
            center.log(id: id, level: .info, message: "step \(index)")
        }

        let item = try! XCTUnwrap(center.items.first(where: { $0.id == id }))
        XCTAssertLessThanOrEqual(item.logEntries.count, OperationCenter.Item.maxRetainedLogEntries)

        // The oldest entries are preserved...
        XCTAssertEqual(item.logEntries.first?.message, "step 0")
        // ...and the most recent entry is always present.
        XCTAssertEqual(item.logEntries.last?.message, "step 9999")
        // ...joined by exactly one elision marker.
        let markers = item.logEntries.filter(\.isElisionMarker)
        XCTAssertEqual(markers.count, 1)
    }

    func testHasWarningsStaysCorrectAfterEntriesAreElided() {
        let id = center.begin(
            title: "Long Op With Warning",
            detail: "starting",
            operationType: .download,
            cliCommand: nil
        ).rowID

        // One warning near the very start of the log, buried well before the
        // point where elision would otherwise discard it if the cap dropped
        // arbitrary entries instead of always keeping the first N.
        center.log(id: id, level: .warning, message: "early warning")
        for index in 0..<10_000 {
            center.log(id: id, level: .info, message: "step \(index)")
        }

        let item = try! XCTUnwrap(center.items.first(where: { $0.id == id }))
        XCTAssertTrue(item.hasWarnings, "A warning within the retained first-N window must still be visible")
        XCTAssertLessThanOrEqual(item.logEntries.count, OperationCenter.Item.maxRetainedLogEntries)
    }

    func testCompletedWarningOutcomeSurvivesElidedMiddleWarning() {
        let id = center.begin(
            title: "Warning Op",
            detail: "starting",
            operationType: .download,
            cliCommand: nil
        ).rowID
        for index in 0..<150 {
            center.log(id: id, level: .info, message: "before \(index)")
        }
        center.log(id: id, level: .warning, message: "middle warning")
        for index in 0..<3_000 {
            center.log(id: id, level: .info, message: "after \(index)")
        }
        center.complete(id: id, detail: "Done")
        let item = center.items.first!
        XCTAssertFalse(item.logEntries.contains { $0.message == "middle warning" })
        XCTAssertEqual(item.logEntryCount, 3_151)
        XCTAssertEqual(item.warningCount, 1)
        XCTAssertEqual(item.latestLogEntry?.message, "after 2999")
        XCTAssertTrue(item.hasWarnings)
        XCTAssertEqual(item.displayStateLabel, "Completed with Warnings")
    }

    func testHasWarningsSeesRecentWarningsAfterElision() {
        let id = center.begin(
            title: "Long Op With Late Warning",
            detail: "starting",
            operationType: .download,
            cliCommand: nil
        ).rowID

        for index in 0..<10_000 {
            center.log(id: id, level: .info, message: "step \(index)")
        }
        center.log(id: id, level: .warning, message: "late warning")

        let item = try! XCTUnwrap(center.items.first(where: { $0.id == id }))
        XCTAssertTrue(item.hasWarnings, "A warning in the retained tail must still be visible")
    }

    func testLogCountBelowCapIsNeverElided() {
        let id = center.begin(title: "Short Op", detail: "starting", operationType: .download, cliCommand: nil).rowID

        for index in 0..<50 {
            center.log(id: id, level: .info, message: "step \(index)")
        }

        let item = try! XCTUnwrap(center.items.first(where: { $0.id == id }))
        XCTAssertEqual(item.logEntries.count, 50)
        XCTAssertFalse(item.logEntries.contains(where: \.isElisionMarker))
    }

    /// Issue 37: the 2,000 cap and its marker survive a save in the project and a load in a new center
    /// (docs/formats/operations-history.md).
    func testTheCapAndItsMarkerSurviveASavedRoundTrip() async throws {
        let scratch = try TestTempDirectory.make(prefix: "OperationLogCapRoundTrip")
        defer { TestTempDirectory.cleanup(scratch) }
        let project = try OperationHistoryTestFiles.makeProject("P.lungfish", in: scratch)
        let route = OperationRouteContext(projectURL: project, windowStateScopeID: nil)
        let recorder = OperationHistoryRecorder(center: center, store: .temporaryForTesting(), captureDelay: 3_600)
        await recorder.restoreSavedRows(for: project, routeContext: route)
        let id = center.begin(title: "Long Op", detail: "starting", operationType: .download, cliCommand: nil,
                              routeContext: route).rowID
        for index in 0..<10_000 {
            center.log(id: id, level: .info, message: "step \(index)")
        }
        center.complete(id: id, detail: "done")
        let live = try XCTUnwrap(center.items.first { $0.id == id })
        recorder.flushSynchronously()

        let relaunched = OperationCenter()
        let again = OperationHistoryRecorder(center: relaunched, store: .temporaryForTesting(), captureDelay: 3_600)
        let rows = await again.restoreSavedRows(for: project, routeContext: route)
        let loaded = await again.loadSavedLog(id: try XCTUnwrap(rows.first))
        XCTAssertTrue(loaded)
        let item = try XCTUnwrap(relaunched.items.first)
        XCTAssertEqual(item.logEntries.count, OperationCenter.Item.maxRetainedLogEntries)
        XCTAssertEqual(item.logEntries.map(\.message), live.logEntries.map(\.message),
                       "The first lines, the marker and the last lines come back in order")
        XCTAssertEqual(item.logEntryCount, 10_000)
        let marker = try XCTUnwrap(live.logEntries.first(where: \.isElisionMarker)).message
        XCTAssertEqual(item.logEntries.filter { $0.message == marker }.count, 1, "One marker: \(marker)")
    }
}
