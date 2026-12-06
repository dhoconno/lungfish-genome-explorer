import AppKit
import Foundation
import XCTest
import LungfishKit
import LungfishKitTestSupport
@testable import LungfishApp

@MainActor
final class OperationResultNavigationTests: XCTestCase {
    private func resultButton(
        operationID: UUID,
        in table: NSTableView
    ) -> NSButton? {
        guard let actionColumn = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == "action" }) else {
            return nil
        }
        let identifier = "operations-results-\(operationID)"
        for row in 0..<table.numberOfRows {
            guard let cell = table.view(atColumn: actionColumn, row: row, makeIfNecessary: true) else { continue }
            if let button = cell.subviews.compactMap({ $0 as? NSButton }).first(where: {
                $0.accessibilityIdentifier() == identifier
            }) {
                return button
            }
        }
        return nil
    }

    func testResultURLChoosesFirstExistingCompletedBundle() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let missing = temporaryDirectory.appendingPathComponent("missing.lungfishref", isDirectory: true)
        let existing = temporaryDirectory.appendingPathComponent("result.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let item = OperationCenter.Item(
            title: "Build reference",
            detail: "Done",
            progress: 1,
            state: .completed,
            operationType: .download,
            bundleURLs: [missing, existing],
            cliCommand: nil
        )

        XCTAssertEqual(OperationResultNavigation.resultURL(for: item), existing.standardizedFileURL)
    }

    func testResultURLDoesNotTreatLooseOutputOrTargetAsViewerResult() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = temporaryDirectory.appendingPathComponent("source.lungfishfastq", isDirectory: true)
        let report = temporaryDirectory.appendingPathComponent("report.tsv")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        try Data().write(to: report)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let item = OperationCenter.Item(
            title: "Export report",
            detail: "Done",
            progress: 1,
            state: .completed,
            operationType: .download,
            outputURLs: [report],
            targetBundleURL: target,
            cliCommand: nil
        )

        XCTAssertNil(OperationResultNavigation.resultURL(for: item))
    }

    func testResultURLAcceptsNativePrimerAnalysisPublishedAsOutput() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let primerAnalysis = temporaryDirectory
            .appendingPathComponent("primer-design.lungfishprimeranalysis", isDirectory: true)
        try FileManager.default.createDirectory(at: primerAnalysis, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let item = OperationCenter.Item(
            title: "Design primers",
            detail: "Done",
            progress: 1,
            state: .completed,
            operationType: .download,
            outputURLs: [primerAnalysis],
            cliCommand: nil
        )

        XCTAssertEqual(OperationResultNavigation.resultURL(for: item), primerAnalysis.standardizedFileURL)
    }

    func testResultURLRequiresCompletedOperation() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let bundle = temporaryDirectory.appendingPathComponent("partial.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let item = OperationCenter.Item(
            title: "Build reference",
            detail: "Working",
            progress: 0.5,
            state: .running,
            operationType: .download,
            bundleURLs: [bundle],
            cliCommand: nil
        )

        XCTAssertNil(OperationResultNavigation.resultURL(for: item))
    }

    func testResultURLRejectsBundleOutsideOriginatingProject() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let project = temporaryDirectory.appendingPathComponent("Project", isDirectory: true)
        let outsideBundle = temporaryDirectory.appendingPathComponent("other.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideBundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let item = OperationCenter.Item(
            title: "Build reference",
            detail: "Done",
            progress: 1,
            state: .completed,
            operationType: .download,
            bundleURLs: [outsideBundle],
            cliCommand: nil,
            routeContext: OperationRouteContext(projectURL: project, windowStateScopeID: nil)
        )

        XCTAssertNil(OperationResultNavigation.resultURL(for: item))
    }

    func testPanelEnablesResultsOnlyForCompletedViewableOutput() throws {
        _ = NSApplication.shared
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let primerAnalysis = temporaryDirectory
            .appendingPathComponent("primer-design.lungfishprimeranalysis", isDirectory: true)
        try FileManager.default.createDirectory(at: primerAnalysis, withIntermediateDirectories: true)

        let completedID = OperationCenter.shared.begin(
            title: "Completed primer design fixture",
            detail: "Finishing",
            operationType: .workflow,
            cliCommand: nil
        ).rowID
        XCTAssertTrue(OperationCenter.shared.complete(
            id: completedID,
            detail: "Done",
            outputURLs: [primerAnalysis]
        ))
        let runningID = OperationCenter.shared.begin(
            title: "Running primer design fixture",
            detail: "Working",
            operationType: .workflow,
            cliCommand: nil
        ).rowID
        defer {
            _ = OperationCenter.shared.complete(id: runningID, detail: "Test cleanup")
            OperationCenter.shared.clearItem(id: runningID)
            OperationCenter.shared.clearItem(id: completedID)
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }

        let panel = OperationsPanelController()
        defer { panel.close() }
        let view = try XCTUnwrap(panel.window?.contentViewController?.view)
        view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(view.findDescendant(ofType: NSTableView.self) {
            $0.accessibilityIdentifier() == "operations-table"
        })

        let completedButton = try XCTUnwrap(resultButton(operationID: completedID, in: table))
        XCTAssertEqual(completedButton.accessibilityIdentifier(), "operations-results-\(completedID)")
        XCTAssertTrue(completedButton.isEnabled)

        let runningButton = try XCTUnwrap(resultButton(operationID: runningID, in: table))
        XCTAssertEqual(runningButton.accessibilityIdentifier(), "operations-results-\(runningID)")
        XCTAssertFalse(runningButton.isEnabled)
    }

    func testStaleWindowRouteFallsBackOnlyToOpenWindowForSameProject() {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let projectURL = URL(fileURLWithPath: "/tmp/results-route-project.lungfish", isDirectory: true)
        let projectSession = ProjectSession()
        projectSession.openReadOnlyFilesystemFallback(at: projectURL)
        let projectController = MainWindowController(window: nil, projectSession: projectSession)
        delegate.mainWindowController = projectController
        delegate.testingSetMainWindowControllers([projectController])

        let item = OperationCenter.Item(
            title: "Persisted result",
            detail: "Done",
            progress: 1,
            state: .completed,
            operationType: .download,
            cliCommand: nil,
            routeContext: OperationRouteContext(
                projectURL: projectURL,
                windowStateScope: WindowStateScope()
            )
        )

        XCTAssertTrue(OperationResultNavigation.targetController(for: item, appDelegate: delegate) === projectController)

        let unrelatedItem = OperationCenter.Item(
            title: "Other result",
            detail: "Done",
            progress: 1,
            state: .completed,
            operationType: .download,
            cliCommand: nil,
            routeContext: OperationRouteContext(
                projectURL: URL(fileURLWithPath: "/tmp/unrelated-project.lungfish", isDirectory: true),
                windowStateScope: WindowStateScope()
            )
        )
        XCTAssertNil(OperationResultNavigation.targetController(for: unrelatedItem, appDelegate: delegate))
    }

    /// ROW12. A BLAST row is begun with no route context, so its Results button must not go to whichever window is key or
    /// was opened last. It goes to the window of the project that holds the result. Two project windows are open, the
    /// delegate's current one is project B, and the search is saved inside project A.
    func testARoutelessResultGoesToTheWindowOfTheProjectThatHoldsIt() throws {
        _ = NSApplication.shared
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let projectA = temporaryDirectory.appendingPathComponent("RoutelessA.lungfish", isDirectory: true)
        let projectB = temporaryDirectory.appendingPathComponent("RoutelessB.lungfish", isDirectory: true)
        let search = projectA.appendingPathComponent(
            "Analyses/kraken2-2026-10-21T18-05-55/blast-verifications/Riboviria-2026-11-11T21-02-28-34e0b879",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: search, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projectB, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: search.appendingPathComponent("blast-result.json"))
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let delegate = AppDelegate()
        let sessionA = ProjectSession()
        sessionA.openReadOnlyFilesystemFallback(at: projectA)
        let controllerA = MainWindowController(window: nil, projectSession: sessionA)
        let sessionB = ProjectSession()
        sessionB.openReadOnlyFilesystemFallback(at: projectB)
        let controllerB = MainWindowController(window: nil, projectSession: sessionB)
        delegate.mainWindowController = controllerB
        delegate.testingSetMainWindowControllers([controllerA, controllerB])

        let item = OperationCenter.Item(
            title: "BLAST Riboviria",
            detail: "Done",
            progress: 1,
            state: .completed,
            operationType: .blastVerification,
            outputURLs: [search],
            cliCommand: nil
        )
        XCTAssertNil(item.routeContext, "the row is begun as the producer begins it, with no route")
        XCTAssertNotNil(OperationResultNavigation.resultURL(for: item), "the search folder holds the record, so it is the result")

        XCTAssertTrue(
            OperationResultNavigation.targetController(for: item, appDelegate: delegate) === controllerA,
            "a routeless result went to another project's window"
        )

        // The project's own window is closed: the row goes to no window, never to the one that is current.
        let delegateWithoutA = AppDelegate()
        delegateWithoutA.mainWindowController = controllerB
        delegateWithoutA.testingSetMainWindowControllers([controllerB])
        XCTAssertNil(
            OperationResultNavigation.targetController(for: item, appDelegate: delegateWithoutA),
            "a routeless result whose project has no open window went to another project's window"
        )
    }

    /// A saved Operations row travels with a copy of its project, and its result opens inside the copy (issue 37 item 6).
    func testARestoredRowsResultsOpenInsideACopy() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let original = parent.appendingPathComponent("Original.lungfish", isDirectory: true)
        let copy = parent.appendingPathComponent("Copy.lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        func route(_ project: URL) -> OperationRouteContext {
            OperationRouteContext(projectURL: project, windowStateScopeID: nil)
        }

        let first = OperationCenter()
        first.failureReportStore = .temporaryForTesting()
        let saver = OperationHistoryRecorder(center: first, store: .temporaryForTesting(), captureDelay: 3_600)
        await saver.restoreSavedRows(for: original, routeContext: route(original))
        let id = first.begin(
            title: "Build reference", detail: "Starting", operationType: .download, cliCommand: nil, routeContext: route(original)
        ).rowID
        _ = first.complete(
            id: id, detail: "Done", bundleURLs: [original.appendingPathComponent("Analyses/Result.lungfishref", isDirectory: true)]
        )
        saver.flushSynchronously()

        try FileManager.default.copyItem(at: original, to: copy)
        let result = copy.appendingPathComponent("Analyses/Result.lungfishref", isDirectory: true)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)

        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        let recorder = OperationHistoryRecorder(center: center, store: .temporaryForTesting(), captureDelay: 3_600)
        await recorder.restoreSavedRows(for: copy, routeContext: route(copy))
        let item = try XCTUnwrap(center.items.first, "the saved row travelled with the copy")
        XCTAssertEqual(item.state, .completed)
        XCTAssertFalse(item.bundleURLs.contains { $0.path.hasPrefix(original.standardizedFileURL.path) }, "no path leads to the original")
        XCTAssertEqual(OperationResultNavigation.resultURL(for: item), result.standardizedFileURL, "the result is the copy's own")
        XCTAssertTrue(OperationResultNavigation.canNavigate(to: item))
    }
}

private extension NSView {
    func findDescendant<T: NSView>(
        ofType type: T.Type,
        where predicate: (T) -> Bool
    ) -> T? {
        if let match = self as? T, predicate(match) { return match }
        for subview in subviews {
            if let match = subview.findDescendant(ofType: type, where: predicate) { return match }
        }
        return nil
    }
}
