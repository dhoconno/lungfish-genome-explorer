// OperationRouteContextWindowLookupTests.swift - A view in any module finds its project window's route context
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// GitHub issue 37, lane GH37-1 row GH37-ROUTE-LOOKUP. Each project window has its own Operations panel, and a row
// lists there when its route context names the window's project. `OperationRouteContext.forWindow` climbs from a
// view's window, through the window a sheet hangs from and then the window a child hangs from, to the first window
// whose controller is an `OperationRouteContextProviding`, which `MainWindowController` is. The UI modules cannot
// see `MainWindowController`, so they call the lookup with `view.window`.

import XCTest
import AppKit
@testable import LungfishApp
import LungfishKit
import LungfishTestSupport

@MainActor
final class OperationRouteContextWindowLookupTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        _ = NSApplication.shared
        root = try TestTempDirectory.make(prefix: "route-context-window-lookup")
    }

    override func tearDownWithError() throws {
        TestTempDirectory.cleanup(root)
    }

    /// A project window over `name`, as the app opens one, and the project folder it shows.
    private func makeProjectWindow(named name: String) throws -> (controller: MainWindowController, project: URL) {
        let project = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let session = ProjectSession()
        session.openReadOnlyFilesystemFallback(at: project)
        let controller = MainWindowController(projectSession: session)
        addTeardownBlock { controller.window?.orderOut(nil) }
        return (controller, project.standardizedFileURL)
    }

    private func makeView(in window: NSWindow?) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        window?.contentView?.addSubview(view)
        return view
    }

    func testAViewInAProjectWindowGetsThatProjectsContext() throws {
        let a = try makeProjectWindow(named: "A.lungfish")
        let b = try makeProjectWindow(named: "B.lungfish")
        let viewInA = makeView(in: a.controller.window)
        let viewInB = makeView(in: b.controller.window)

        let contextA = try XCTUnwrap(OperationRouteContext.forWindow(viewInA.window), "a view in a project window found no context")
        let contextB = try XCTUnwrap(OperationRouteContext.forWindow(viewInB.window))
        XCTAssertEqual(contextA.projectURL, a.project)
        XCTAssertEqual(contextB.projectURL, b.project)
        XCTAssertEqual(contextA.windowStateScopeID, a.controller.projectSession.windowStateScope.id)
        XCTAssertNotEqual(contextA, contextB, "two project windows gave one context")
    }

    func testAViewInASheetOnTheProjectWindowGetsTheWindowsProject() throws {
        let a = try makeProjectWindow(named: "A.lungfish")
        let window = try XCTUnwrap(a.controller.window)
        window.orderFront(nil)
        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let sheetView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        sheet.contentView = sheetView
        window.beginSheet(sheet) { _ in }
        addTeardownBlock { window.endSheet(sheet) }
        XCTAssertTrue(sheet.sheetParent === window, "the sheet did not attach to the project window")

        let context = try XCTUnwrap(OperationRouteContext.forWindow(sheetView.window), "a view in a sheet found no context")
        XCTAssertEqual(context.projectURL, a.project)
    }

    func testAViewInAChildWindowGetsTheParentsContext() throws {
        let a = try makeProjectWindow(named: "A.lungfish")
        let window = try XCTUnwrap(a.controller.window)
        let child = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let childView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        child.contentView = childView
        window.addChildWindow(child, ordered: .above)
        addTeardownBlock { window.removeChildWindow(child) }

        let context = try XCTUnwrap(OperationRouteContext.forWindow(childView.window), "a view in a child window found no context")
        XCTAssertEqual(context.projectURL, a.project)
    }

    func testAViewInAPlainWindowAndNoWindowGetNoContext() throws {
        _ = try makeProjectWindow(named: "A.lungfish")
        let plain = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let plainView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        plain.contentView = plainView

        XCTAssertNil(OperationRouteContext.forWindow(plainView.window), "a plain window got a project's context")
        XCTAssertNil(OperationRouteContext.forWindow(nil), "no window got a context")
        XCTAssertNil(OperationRouteContext.forWindow(NSView().window), "a view in no window got a context")
    }
}
