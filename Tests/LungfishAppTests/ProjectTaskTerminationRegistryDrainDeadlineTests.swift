// ProjectTaskTerminationRegistryDrainDeadlineTests.swift - Quit Anyway goes on past a task that ignores its cancel
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import XCTest
import Foundation
import LungfishTestSupport
@testable import LungfishApp

/// QUIT-ANYWAY-NO-DEADLINE (backlog-zero lane W3D-9). Quit cancels the project tasks and waits for them. A task that
/// ignores its cancel kept that wait open for good, so the person's only way out was Force Quit, which ends with no
/// cancel at all. The wait now ends at `projectTaskDrainTimeout`, and Quit goes on.
@MainActor
final class ProjectTaskTerminationRegistryDrainDeadlineTests: XCTestCase {
    func testCancelAndWaitGoesOnPastATaskThatIgnoresItsCancel() async {
        let savedTimeout = ProjectTaskTerminationRegistry.projectTaskDrainTimeout
        ProjectTaskTerminationRegistry.projectTaskDrainTimeout = .milliseconds(200)
        let hold = TaskHold()
        let stuck = ProjectTaskTerminationRegistry.start { await hold.wait() }
        // The task ends only when the test releases it, which tear-down does whether or not the wait returned.
        addTeardownBlock { @MainActor in
            hold.release()
            await stuck.value
            await waitUntil { !ProjectTaskTerminationRegistry.hasPendingTasks }
            ProjectTaskTerminationRegistry.projectTaskDrainTimeout = savedTimeout
        }
        await waitUntil { hold.isWaiting }
        XCTAssertTrue(hold.isWaiting, "the task is at work before Quit cancels it")

        let returned = expectation(description: "cancelAndWait returns")
        Task { @MainActor in
            await ProjectTaskTerminationRegistry.cancelAndWait()
            returned.fulfill()
        }

        await fulfillment(of: [returned], timeout: 2)
        XCTAssertTrue(stuck.isCancelled, "Quit cancelled the task before it gave up the wait")
        XCTAssertTrue(hold.isWaiting, "the task ignored its cancel, so the wait ended at its deadline")
    }

    // MARK: - Helpers

    /// Work that ignores its cancel and keeps running until the test releases it.
    @MainActor
    private final class TaskHold {
        private var continuation: CheckedContinuation<Void, Never>?
        private var isReleased = false

        var isWaiting: Bool { continuation != nil }

        func wait() async {
            guard !isReleased else { return }
            await withCheckedContinuation { continuation = $0 }
        }

        func release() {
            isReleased = true
            continuation?.resume()
            continuation = nil
        }
    }
}
