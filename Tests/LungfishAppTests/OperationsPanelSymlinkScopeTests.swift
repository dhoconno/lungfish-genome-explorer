// OperationsPanelSymlinkScopeTests.swift - BLAST-REATTACH-SYMLINK-NO-PANEL: a project reached through a symlink
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest
@testable import LungfishApp
@testable import LungfishKit

@MainActor
final class OperationsPanelSymlinkScopeTests: XCTestCase {

    /// BLAST-REATTACH-SYMLINK-NO-PANEL. A search re-attached from a record written through a symlink names the project
    /// by the link, and the project window names it by the real folder, or the other way round. Either way the project's
    /// panel lists the row. Before the fix the paths were only standardized, so the row listed in no project's panel.
    func testAPanelThroughASymlinkListsARowAtTheRealPathAndTheOtherWayRound() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("OperationsPanelSymlink-\(UUID().uuidString)", isDirectory: true)
        let real = root.appendingPathComponent("Real.lungfish", isDirectory: true)
        let link = root.appendingPathComponent("Link.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: real.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let shared = OperationCenter.shared
        let realID = shared.begin(title: "Symlink scope row at the real path", detail: "", operationType: .download,
                                  cliCommand: nil,
                                  routeContext: OperationRouteContext(projectURL: real, windowStateScopeID: nil)).rowID
        let linkID = shared.begin(title: "Symlink scope row through the link", detail: "", operationType: .download,
                                  cliCommand: nil,
                                  routeContext: OperationRouteContext(projectURL: link, windowStateScopeID: nil)).rowID
        defer {
            for id in [realID, linkID] {
                shared.complete(id: id, detail: "done", finishedAt: Date())
                shared.clearItem(id: id)
            }
        }
        let realItem = try XCTUnwrap(shared.items.first { $0.id == realID })
        let linkItem = try XCTUnwrap(shared.items.first { $0.id == linkID })

        XCTAssertTrue(OperationsPanelScope(projectURL: link).shows(realItem),
                      "The panel of the project opened through the link lists the row at the real path")
        XCTAssertTrue(OperationsPanelScope(projectURL: real).shows(linkItem),
                      "The panel of the project at the real path lists the row recorded through the link")
        let other = OperationsPanelScope(projectURL: root.appendingPathComponent("Other.lungfish", isDirectory: true))
        XCTAssertFalse(other.shows(realItem), "Another project's panel still leaves the row out")
        XCTAssertFalse(other.shows(linkItem))
        XCTAssertEqual(OperationsPanelScope.resolvedURL(of: link).path, OperationsPanelScope.resolvedURL(of: real).path, "A link and its folder resolve to one path")
    }
}
