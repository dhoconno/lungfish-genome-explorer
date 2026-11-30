// ViewSwitchViewStateDrivers+InspectorVisitRoutes.swift - The routes that end or begin the Inspector's visit without
// `displayContent`
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// INSP-ROUTES. A project change blanks the window, and `resetInspectorForProjectChange` emptied the Inspector without
// ending its visit, so a tab picked on the blank window was kept for the reference shown before it.

import XCTest
@testable import LungfishApp
import LungfishTestSupport

extension ViewSwitchViewStateTests {
    /// A project change shows no item, so a pick made then is kept for none, and the reference shown before opens on
    /// its own tab when it is shown again.
    func testInspectorPickAfterAProjectChangeIsNotKeptForTheReferenceShownBefore() async throws {
        let driver = ReferenceViewStateDriver(route: .reference)
        let (fixture, _) = try await fixtures(for: driver)
        let harness = try ViewSwitchWindowHarness()
        defer { harness.close() }
        harness.keepViews(in: loadedStore())
        try await settledShow(fixture, in: harness, driver: driver)
        harness.split.resetWindowForProjectChange()
        pick(.analysis, in: harness)

        try await settledShow(fixture, in: harness, driver: driver)
        XCTAssertEqual(shownTab(in: harness), .bundle, "a pick on the blank window after a project change is no item's")
    }
}
