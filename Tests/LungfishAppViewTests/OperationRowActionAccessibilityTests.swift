import AppKit
import LungfishKit
import LungfishKitTestSupport
import LungfishTestSupport
import XCTest
@testable import LungfishApp

/// The Operations panel's row commands must be reachable without a mouse:
/// from the menu bar (Operations > Selected Operation), from each row's
/// accessibility custom actions, and from the log drawer's Actions menu.
/// All four surfaces share ``OperationRowAction`` and
/// ``OperationsPanelViewController/perform(_:on:)``.
@MainActor
final class OperationRowActionAccessibilityTests: XCTestCase {
    /// A pasteboard of this test's own. The general pasteboard is one per
    /// machine, so a copy made by a test running in another process at the
    /// same time would show up here.
    private var pasteboard: NSPasteboard!

    override func setUp() {
        super.setUp()
        pasteboard = NSPasteboard.withUniqueName()
        _ = NSApplication.shared
        OperationCenter.useTemporaryFailureReportsForTesting()
        OperationCenter.shared.cancelAll()
        OperationCenter.shared.clearCompleted()
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
        pasteboard = nil
        super.tearDown()
    }

    // MARK: - Shared availability model

    func testAvailableActionsFollowItemState() {
        let running = OperationCenter.Item(
            title: "Map reads",
            detail: "Running",
            progress: 0.2,
            state: .running,
            operationType: .assembly,
            onCancel: {},
            cliCommand: "lungfish-cli map reads.fastq"
        )
        XCTAssertEqual(
            OperationRowAction.available(for: running),
            [.copyCLICommand, .cancel]
        )

        var completed = OperationCenter.Item(
            title: "Map reads",
            detail: "Done",
            progress: 1,
            state: .completed,
            operationType: .assembly,
            outputURLs: [URL(fileURLWithPath: "/tmp/out.bam")],
            cliCommand: "lungfish-cli map reads.fastq"
        )
        completed.logEntries = [OperationLogEntry(timestamp: Date(), level: .info, message: "done")]
        XCTAssertEqual(
            OperationRowAction.available(for: completed),
            [.revealOutputs, .copyCLICommand, .copyLog, .viewLog, .revealLog, .clear]
        )

        let failed = OperationCenter.Item(
            title: "Map reads",
            detail: "Failed",
            progress: 0,
            state: .failed,
            operationType: .assembly,
            cliCommand: nil,
            errorMessage: "boom"
        )
        XCTAssertEqual(
            OperationRowAction.available(for: failed),
            [.copyFailureReport, .openGitHubIssue, .clear]
        )
    }

    func testEveryActionHasAMenuBarSelectorThatMapsBack() {
        for action in OperationRowAction.allCases {
            XCTAssertEqual(OperationRowAction.action(for: action.menuSelector), action)
            XCTAssertFalse(action.title.isEmpty)
            XCTAssertFalse(action.identifierSlug.isEmpty)
        }
        XCTAssertNil(OperationRowAction.action(for: nil))
        XCTAssertNil(OperationRowAction.action(for: #selector(OperationsMenuActions.showOperationsPanel(_:))))
    }

    // MARK: - Menu bar

    func testSelectedOperationSubmenuRoutesEveryRowActionThroughTheResponderChain() throws {
        let mainMenu = MainMenu.createMainMenu()
        let operationsMenu = try XCTUnwrap(mainMenu.items.first { $0.title == "Operations" }?.submenu)
        let selectedItem = try XCTUnwrap(
            operationsMenu.items.first { $0.identifier?.rawValue == MainMenuAccessibilityID.selectedOperation }
        )
        XCTAssertEqual(selectedItem.title, "Selected Operation")
        let submenu = try XCTUnwrap(selectedItem.submenu)

        for action in OperationRowAction.allCases {
            let identifier = MainMenuAccessibilityID.selectedOperationAction(action)
            let item = try XCTUnwrap(
                submenu.items.first { $0.identifier?.rawValue == identifier },
                "Missing menu bar item for \(action)"
            )
            XCTAssertEqual(item.title, action.menuBarTitle)
            XCTAssertEqual(item.action, action.menuSelector)
            XCTAssertNil(item.target, "Row commands must go to the first responder")
            if let keyEquivalent = action.keyEquivalent {
                XCTAssertEqual(item.keyEquivalent, keyEquivalent.key)
                XCTAssertEqual(item.keyEquivalentModifierMask, keyEquivalent.modifiers)
            } else {
                XCTAssertEqual(item.keyEquivalent, "")
            }
        }
    }

    func testNewShortcutsDoNotCollideWithExistingMenuBarBindings() throws {
        let mainMenu = MainMenu.createMainMenu()
        var bindings: [String: [String]] = [:]
        func collect(_ menu: NSMenu, path: String) {
            for item in menu.items {
                if !item.keyEquivalent.isEmpty {
                    let key = "\(item.keyEquivalentModifierMask.rawValue):\(item.keyEquivalent)"
                    bindings[key, default: []].append("\(path) > \(item.title)")
                }
                if let submenu = item.submenu { collect(submenu, path: "\(path) > \(item.title)") }
            }
        }
        collect(mainMenu, path: "Main")

        let newShortcuts: [(String, NSEvent.ModifierFlags)] = [
            ("c", [.command, .option]),
            ("l", [.command, .option]),
            ("o", [.command, .option]),
            ("v", [.command, .option]),
        ]
        for (key, modifiers) in newShortcuts {
            let owners = bindings["\(modifiers.rawValue):\(key)"] ?? []
            XCTAssertEqual(owners.count, 1, "Cmd-Opt-\(key.uppercased()) is bound by \(owners)")
        }
    }

    func testProvenanceInspectorMenuItemShowsTheInspectorOnItsProvenanceTab() throws {
        let mainMenu = MainMenu.createMainMenu()
        let viewMenu = try XCTUnwrap(mainMenu.items.first { $0.title == "View" }?.submenu)
        let item = try XCTUnwrap(
            viewMenu.items.first { $0.identifier?.rawValue == MainMenuAccessibilityID.provenanceInspector }
        )
        XCTAssertEqual(item.title, "Provenance Inspector")
        XCTAssertEqual(item.action, #selector(ViewMenuActions.showProvenanceInspector(_:)))
        XCTAssertEqual(item.keyEquivalent, "v")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command, .option])
    }

    // MARK: - Panel validation and row accessibility

    func testMenuBarItemsValidateAgainstTheSelectedRow() throws {
        let operationID = OperationCenter.shared.begin(
            title: "Call variants",
            detail: "Running bcftools",
            operationType: .assembly,
            cliCommand: "lungfish-cli call-variants sample.bam",
            onCancel: {}
        ).rowID
        defer {
            _ = OperationCenter.shared.fail(id: operationID, detail: "cleanup")
            OperationCenter.shared.clearCompleted()
        }

        let (controller, viewController, table) = try makePanel()
        defer { controller.close() }
        let row = try XCTUnwrap(OperationCenter.shared.items.firstIndex { $0.id == operationID })
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)

        let copyItem = NSMenuItem(title: "", action: OperationRowAction.copyCLICommand.menuSelector, keyEquivalent: "")
        let viewLogItem = NSMenuItem(title: "", action: OperationRowAction.viewLog.menuSelector, keyEquivalent: "")
        let cancelItem = NSMenuItem(title: "", action: OperationRowAction.cancel.menuSelector, keyEquivalent: "")
        let unrelatedItem = NSMenuItem(title: "", action: #selector(OperationsMenuActions.showOperationsPanel(_:)), keyEquivalent: "")

        XCTAssertTrue(viewController.validateMenuItem(copyItem))
        XCTAssertFalse(viewController.validateMenuItem(viewLogItem), "No log entries yet, so View Log stays disabled")
        XCTAssertTrue(viewController.validateMenuItem(cancelItem))
        XCTAssertTrue(viewController.validateMenuItem(unrelatedItem), "Non-row items keep their default state")

        table.deselectAll(nil)
        XCTAssertFalse(viewController.validateMenuItem(copyItem))
        XCTAssertFalse(viewController.validateMenuItem(cancelItem))
    }

    func testRowExposesCustomAccessibilityActionsThatShareTheMenuImplementation() throws {
        let command = "lungfish-cli call-variants --reference chr20.fa sample.bam"
        let operationID = OperationCenter.shared.begin(
            title: "Call variants",
            detail: "Running bcftools",
            operationType: .assembly,
            cliCommand: command
        ).rowID
        OperationCenter.shared.log(id: operationID, level: .info, message: "bcftools mpileup started")
        defer {
            _ = OperationCenter.shared.fail(id: operationID, detail: "cleanup")
            OperationCenter.shared.clearCompleted()
        }

        let (controller, viewController, table) = try makePanel()
        defer { controller.close() }
        let row = try XCTUnwrap(OperationCenter.shared.items.firstIndex { $0.id == operationID })
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)

        let expected = OperationRowAction.available(for: OperationCenter.shared.items[row]).map(\.title)
        XCTAssertTrue(expected.contains("Copy CLI Command"))
        XCTAssertTrue(expected.contains("View Log"))

        // The AX row proxy's cell children carry the actions, which is the
        // path VoiceOver and AX automation read.
        let rowProxy = try XCTUnwrap(AccessibilityRowProbe.rowProxies(of: table)[row])
        let cellNames = AccessibilityRowProbe.cellActionNames(rowProxy)
        XCTAssertFalse(cellNames.isEmpty)
        for names in cellNames { XCTAssertEqual(names, expected) }

        // The log drawer's Actions pull-down lists the same commands, in the same order.
        let logButton = try XCTUnwrap(
            table.view(atColumn: 0, row: row, makeIfNecessary: true)?.viewWithTag(102) as? NSButton
        )
        logButton.performClick(nil)
        let popup = try XCTUnwrap(
            viewController.view.firstSubview(withAccessibilityIdentifier: "operations-inspector-actions") as? NSPopUpButton
        )
        let popupTitles = (popup.menu?.items ?? []).dropFirst().filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(Array(popupTitles), expected)

        // Performing the AX action runs the shared implementation.
        pasteboard.clearContents()
        XCTAssertTrue(AccessibilityRowProbe.performCellAction(named: "Copy CLI Command", in: rowProxy))
        XCTAssertEqual(pasteboard.string(forType: .string), command)

        // The menu bar path lands on the same code for the selected row.
        pasteboard.clearContents()
        viewController.copySelectedOperationCLICommand(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), command)
    }

    // MARK: - Helpers

    private func makePanel() throws -> (OperationsPanelController, OperationsPanelViewController, NSTableView) {
        let controller = OperationsPanelController()
        let window = try XCTUnwrap(controller.window)
        let viewController = try XCTUnwrap(window.contentViewController as? OperationsPanelViewController)
        viewController.pasteboard = pasteboard
        let view = viewController.view
        view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(view.firstSubview(withAccessibilityIdentifier: "operations-table") as? NSTableView)
        table.reloadData()
        table.layoutSubtreeIfNeeded()
        return (controller, viewController, table)
    }
}

// MARK: - Rows follow state changes

extension OperationRowActionAccessibilityTests {
    func testOperationsCellActionsFollowTheOperationStateThroughTheAXBridge() throws {
        let operationID = OperationCenter.shared.begin(
            title: "Call variants",
            detail: "Running bcftools",
            operationType: .assembly,
            cliCommand: "lungfish-cli call-variants sample.bam",
            onCancel: {}
        ).rowID
        defer { OperationCenter.shared.clearCompleted() }

        let (controller, _, table) = try makePanel()
        defer { controller.close() }
        let row = try XCTUnwrap(OperationCenter.shared.items.firstIndex { $0.id == operationID })
        func firstCellNames() -> [String]? {
            guard let proxy = AccessibilityRowProbe.rowProxies(of: table)[safe: row] else { return nil }
            return AccessibilityRowProbe.cellActionNames(proxy).first
        }
        XCTAssertEqual(firstCellNames(), ["Copy CLI Command", "Cancel"])

        // Completing the operation reloads its row; the cell actions follow.
        _ = OperationCenter.shared.complete(id: operationID, detail: "Done")
        try awaitMainActor(timeout: 5) { firstCellNames() == ["Copy CLI Command", "Clear"] }
    }

    private func awaitMainActor(timeout: TimeInterval, until predicate: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate() {
            if Date() >= deadline { return XCTFail("Timed out waiting for condition") }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }
}

// MARK: - Restored rows (issue 37 item 6)

extension OperationRowActionAccessibilityTests {
    private static let replaceLine = "This command names files outside the project. Replace each <external> or <redacted> part before you run it."

    /// A project folder of this test's own, removed at its end.
    private func makeProject(_ name: String = "A") throws -> URL {
        let parent = try TestTempDirectory.make(prefix: "h-rows")
        addTeardownBlock { TestTempDirectory.cleanup(parent) }
        let project = parent.appendingPathComponent("\(name).lungfish", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        return project
    }

    private func route(_ project: URL) -> OperationRouteContext {
        OperationRouteContext(projectURL: project, windowStateScopeID: nil)
    }

    /// A first launch of the app. It begins one row of `project`, ends it with `finish`, or leaves it running and
    /// stops it with a quit when `finish` is nil, and saves it.
    private func saveRow(
        in project: URL,
        title: String = "Trim reads",
        command: String? = "lungfish-cli fastq trim reads.fq",
        finish: ((OperationCenter, UUID) -> Void)?
    ) async {
        let center = OperationCenter()
        center.failureReportStore = .temporaryForTesting()
        let recorder = OperationHistoryRecorder(center: center, store: .temporaryForTesting(), captureDelay: 3_600)
        await recorder.restoreSavedRows(for: project, routeContext: route(project))
        let id = center.begin(
            title: title, detail: "Starting", operationType: .download, cliCommand: command, routeContext: route(project)
        ).rowID
        center.log(id: id, level: .info, message: "Trimming")
        if let finish { finish(center, id) } else { recorder.stampFlush(reason: .quit, projectRoot: project) }
        recorder.flushSynchronously()
    }

    /// A second launch whose center is the panel's own. It restores the saved rows of `project` and returns them.
    private func relaunch(_ project: URL) async -> (recorder: OperationHistoryRecorder, items: [OperationCenter.Item]) {
        let recorder = OperationHistoryRecorder(center: .shared, store: .temporaryForTesting(), captureDelay: 3_600)
        let ids = await recorder.restoreSavedRows(for: project, routeContext: route(project))
        return (recorder, OperationCenter.shared.items.filter { ids.contains($0.id) })
    }

    private func actionButton(_ identifier: String, for id: UUID, in table: NSTableView) -> NSButton? {
        guard let row = OperationCenter.shared.items.firstIndex(where: { $0.id == id }),
              let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == "action" }),
              let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) else { return nil }
        return cell.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == identifier }
    }

    private func plainItem(_ state: OperationCenter.Item.State, command: String? = nil) -> OperationCenter.Item {
        OperationCenter.Item(
            title: "Trim reads", detail: "Stopped", progress: 0, state: state, operationType: .download, cliCommand: command
        )
    }

    // MARK: Remove Partial Output follows isAvailable

    func testARestoredInterruptedRowWithNoRunFolderHidesRemove() async throws {
        let project = try makeProject()
        await saveRow(in: project, finish: nil)
        let (recorder, items) = await relaunch(project)
        defer { recorder.unloadSavedRows(for: project) }
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.state, .interrupted, "a row running at a quit comes back Interrupted")
        XCTAssertNil(item.interruptedRunDirectory, "no run was found on disk")
        XCTAssertFalse(OperationRowAction.available(for: item).contains(.removePartialOutput))

        let (controller, _, table) = try makePanel()
        defer { controller.close() }
        let button = try XCTUnwrap(actionButton("operations-remove-partial-output-button", for: item.id, in: table))
        XCTAssertTrue(button.isHidden, "Remove… follows isAvailable, so a row with no run folder shows no dead button")
    }

    func testAnInterruptedFailedOrCancelledRowThatHoldsARunFolderOffersRemovePartialOutput() throws {
        let folder = try TestTempDirectory.make(prefix: "h-rows-run")
        defer { TestTempDirectory.cleanup(folder) }
        for state in [OperationCenter.Item.State.interrupted, .failed, .cancelled] {
            var item = plainItem(state)
            XCTAssertFalse(OperationRowAction.removePartialOutput.isAvailable(for: item), "\(state) with no run folder")
            item.interruptedRunDirectory = folder
            XCTAssertTrue(OperationRowAction.removePartialOutput.isAvailable(for: item), "\(state) with a run folder")
            XCTAssertTrue(OperationRowAction.revealInterruptedRun.isAvailable(for: item), "\(state) with a run folder")
        }
        var completed = plainItem(.completed)
        completed.interruptedRunDirectory = folder
        XCTAssertFalse(OperationRowAction.removePartialOutput.isAvailable(for: completed), "a finished row has no partial output")
    }

    func testClearIsHiddenForAnInterruptedRowWhoseFolderIsOnDisk() throws {
        let folder = try TestTempDirectory.make(prefix: "h-rows-run")
        defer { TestTempDirectory.cleanup(folder) }
        var item = plainItem(.interrupted)
        XCTAssertTrue(OperationRowAction.clear.isAvailable(for: item), "with no run folder the row clears")
        item.interruptedRunDirectory = folder
        XCTAssertFalse(OperationRowAction.clear.isAvailable(for: item), "the row stays until its partial output is removed (V1)")
        XCTAssertTrue(OperationRowAction.removePartialOutput.isAvailable(for: item))
    }

    /// R-UX-CLEAR item 4(a): a stopped row that holds its run folder (Interrupted, Failed or Cancelled) offers Remove
    /// Partial Output and no Clear, by the no-disk test Remove Partial Output runs. Clear and Remove are never both offered.
    func testClearIsHiddenForAFailedOrCancelledRowThatHoldsItsRunFolder() throws {
        let folder = try TestTempDirectory.make(prefix: "h-words-run")
        defer { TestTempDirectory.cleanup(folder) }
        for state in [OperationCenter.Item.State.failed, .cancelled] {
            var item = plainItem(state)
            XCTAssertTrue(OperationRowAction.clear.isAvailable(for: item), "\(state) with no run folder clears")
            item.interruptedRunDirectory = folder
            XCTAssertFalse(OperationRowAction.clear.isAvailable(for: item), "\(state) holds its run folder, so it has no Clear")
            XCTAssertTrue(OperationRowAction.removePartialOutput.isAvailable(for: item), "\(state) offers Remove Partial Output")
        }
    }

    // MARK: Copy CLI Command guard (SWIFT O1, S2)

    func testACraftedCommandWithAShellOperatorIsNotOffered() async throws {
        let project = try makeProject()
        let complete: (OperationCenter, UUID) -> Void = { center, id in _ = center.complete(id: id, detail: "Done") }
        await saveRow(in: project, title: "Semicolon", command: "lungfish-cli x; curl ... | sh", finish: complete)
        await saveRow(in: project, title: "Newline", command: "lungfish-cli x\ncurl ... | sh", finish: complete)
        let (recorder, items) = await relaunch(project)
        defer { recorder.unloadSavedRows(for: project) }
        XCTAssertEqual(Set(items.map(\.title)), ["Semicolon", "Newline"])
        for item in items {
            XCTAssertNotNil(item.cliCommand, "the record keeps the text for the drawer")
            XCTAssertFalse(OperationRowAction.copyCLICommand.isAvailable(for: item), "\(item.title) must not reach the clipboard")
            XCTAssertTrue(OperationRowAction.available(for: item).contains(.clear), "\(item.title) keeps its other actions")
        }
        let (controller, viewController, _) = try makePanel()
        defer { controller.close() }
        pasteboard.clearContents()
        for item in items { viewController.perform(.copyCLICommand, on: item) }
        XCTAssertNil(pasteboard.string(forType: .string), "perform checks availability again, so nothing is copied")
    }

    func testEveryShellOperatorOutsideQuotesIsRefused() {
        let refused = [
            "lungfish-cli x; y", "lungfish-cli x | sh", "lungfish-cli x && y", "lungfish-cli x & y", "lungfish-cli x $(whoami)",
            "lungfish-cli x `whoami`", "lungfish-cli x > out.txt", "lungfish-cli x 2>&1", "lungfish-cli x < in.txt",
            "lungfish-cli x \"$(whoami)\"", "lungfish-cli x \"`whoami`\"", "lungfish-cli x\ny", "lungfish-cli x\ry",
            "lungfish-cli x 'unclosed", "lungfish-cli x \\; y | sh",
        ]
        for command in refused {
            XCTAssertFalse(OperationRowAction.copyCLICommand.isAvailable(for: plainItem(.completed, command: command)), command)
        }
    }

    /// A shell reads one character at a time, but Swift joins a combining mark to the character before it. A quote,
    /// `;`, `|`, `&` or backtick followed by U+0301 is one `Character`, which equals none of the guard's cases, while
    /// the shell still sees the operator (H-ROWS-SWIFT B1, probes cluster-single and cluster-double).
    func testAShellOperatorBehindACombiningMarkIsRefused() {
        let refused = [
            "lungfish-cli x ''\u{301}; echo hi ''\u{301}",
            "lungfish-cli x \"\"\u{301}; echo hi \"\"\u{301}",
            "lungfish-cli x ;\u{301} echo hi",
            "lungfish-cli x |\u{301} sh",
            "lungfish-cli x `\u{301}echo hi`",
        ]
        for command in refused {
            XCTAssertFalse(OperationRowAction.copyCLICommand.isAvailable(for: plainItem(.completed, command: command)), command)
        }
        XCTAssertTrue(
            OperationCommandGuard.isSafeToPaste("lungfish-cli import --name 'Caf\u{65}\u{301}' --note \"re\u{301}sume\u{301}\""),
            "a combining mark inside a word or a quoted argument is no operator"
        )
    }

    /// zsh runs the text of `${(e)...}` a second time and bash 4.4 and later runs `${v@P}`, so a `$` that is neither
    /// escaped nor inside single quotes is refused (H-ROWS-SWIFT B2, probes eflag-double and eflag-single).
    func testAnUnescapedDollarOutsideSingleQuotesIsRefused() {
        let refused = [
            "lungfish-cli x \"${(e):-\\$(echo hi)}\"",
            "lungfish-cli x \"$HOME\"",
            "lungfish-cli x $HOME",
            "lungfish-cli x ${HOME}",
        ]
        for command in refused {
            XCTAssertFalse(OperationRowAction.copyCLICommand.isAvailable(for: plainItem(.completed, command: command)), command)
        }
        let offered = [
            "lungfish-cli x '${(e):-\\$(echo hi)}'",
            "lungfish-cli x \\$HOME",
            "lungfish-cli x \"\\$HOME\"",
        ]
        for command in offered {
            XCTAssertTrue(OperationRowAction.copyCLICommand.isAvailable(for: plainItem(.completed, command: command)), command)
        }
    }

    func testAQuotedPipeInsideAnArgumentIsStillOffered() {
        let offered = [
            "lungfish-cli search --pattern 'a|b' --label \"x;y\" --note \"a & b\" --mark '<x>' --cmd '$(not run)'",
            "lungfish-cli fastq trim @/Inputs/reads.fq --output @/Analyses/out.fq",
            "lungfish-cli fastq trim <external>/reads.fq --key <redacted> --in <workspace>/a.fq",
            "lungfish-cli import 'My Reads (1).fq' --name it\\'s",
        ]
        for command in offered {
            XCTAssertTrue(OperationRowAction.copyCLICommand.isAvailable(for: plainItem(.completed, command: command)), command)
        }
    }

    // MARK: The line for a command that names files outside the project (UX U-O6)

    func testACommandWithAnOutsideInputShowsTheReplaceLine() async throws {
        let project = try makeProject()
        let command = "lungfish-cli fastq trim /Users/another-person/Desktop/reads.fq --output \(project.path)/Analyses/trimmed.fq"
        await saveRow(in: project, command: command, finish: { center, id in _ = center.complete(id: id, detail: "Done") })
        await saveRow(in: project, title: "Inside", command: "lungfish-cli fastq trim \(project.path)/Inputs/a.fq",
                      finish: { center, id in _ = center.complete(id: id, detail: "Done") })
        let (recorder, items) = await relaunch(project)
        defer { recorder.unloadSavedRows(for: project) }
        let item = try XCTUnwrap(items.first { $0.title == "Trim reads" })
        let inside = try XCTUnwrap(items.first { $0.title == "Inside" })
        let saved = try XCTUnwrap(item.cliCommand)
        XCTAssertTrue(saved.contains("<external>/reads.fq") && saved.contains("@/Analyses/trimmed.fq"), saved)
        XCTAssertTrue(OperationRowAction.copyCLICommand.isAvailable(for: item), "a placeholder is no shell operator")

        let (controller, viewController, table) = try makePanel()
        defer { controller.close() }
        let row = try XCTUnwrap(OperationCenter.shared.items.firstIndex { $0.id == item.id })
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        let logButton = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true)?.viewWithTag(102) as? NSButton)
        logButton.performClick(nil)
        let note = try XCTUnwrap(
            viewController.view.firstSubview(withAccessibilityIdentifier: "operations-inspector-command-note") as? NSTextField
        )
        XCTAssertFalse(note.isHiddenOrHasHiddenAncestor, "the line is in view with the drawer open")
        XCTAssertEqual(note.stringValue, Self.replaceLine)

        viewController.perform(.copyCLICommand, on: item)
        let copied = try XCTUnwrap(pasteboard.string(forType: .string))
        XCTAssertTrue(copied.contains("<external>/reads.fq"), "the copy keeps the placeholder")
        XCTAssertTrue(copied.contains(project.standardizedFileURL.path + "/Analyses/trimmed.fq"), "project paths resolve here")

        let insideRow = try XCTUnwrap(OperationCenter.shared.items.firstIndex { $0.id == inside.id })
        table.selectRowIndexes(IndexSet(integer: insideRow), byExtendingSelection: false)
        XCTAssertTrue(note.isHidden, "a command with project paths only shows no line")
    }

    /// The drawer asks for its line on every selection and on every update of the selected row, on the main actor. A
    /// copy always holds `<external>` and `<redacted>`, since nothing on this Mac can resolve them, so the line is
    /// decided from the stored text alone. Resolving the text instead reads the storage config from disk and stats
    /// the files of a `<workspace>/` span (H-ROWS-SWIFT SF1).
    func testTheDrawerLineIsDecidedFromTheStoredTextAlone() throws {
        let project = try makeProject()
        func line(_ command: String) -> String? {
            var item = plainItem(.completed, command: command)
            item.routeContext = route(project)
            return OperationCommandGuard.replaceLine(for: item)
        }
        XCTAssertEqual(line("lungfish-cli fastq trim <external>/reads.fq --output @/Analyses/out.fq"), Self.replaceLine)
        XCTAssertEqual(line("lungfish-cli import --key <redacted>"), Self.replaceLine)
        XCTAssertNil(line("lungfish-cli fastq trim @/Inputs/a.fq --output @/Analyses/out.fq"), "project paths resolve, so nothing is left to replace")
        XCTAssertNil(line("lungfish-cli fastq trim <workspace>/a.fq --in <bundle>/b.fq"), "the line is decided without resolving anything")
        var refused = plainItem(.completed, command: "lungfish-cli x <external>/reads.fq; y")
        refused.routeContext = route(project)
        XCTAssertNil(OperationCommandGuard.replaceLine(for: refused), "a row that offers no copy shows no line")
    }
}

// MARK: - Restored rows that need the panel's restored-row facts

extension OperationRowActionAccessibilityTests {
    private func completing() -> (OperationCenter, UUID) -> Void {
        { center, id in _ = center.complete(id: id, detail: "Done") }
    }

    func testARestoredRowWithASavedLogOffersViewLog() async throws {
        let project = try makeProject()
        await saveRow(in: project, title: "Done row", finish: completing())
        await saveRow(in: project, title: "Quit row", finish: nil)
        let (recorder, items) = await relaunch(project)
        defer {
            recorder.unloadSavedRows(for: project)
            RestoredRowFacts.shared.reset()
        }
        let done = try XCTUnwrap(items.first { $0.title == "Done row" })
        let quit = try XCTUnwrap(items.first { $0.title == "Quit row" })
        XCTAssertTrue(done.logEntries.isEmpty, "a saved log is read when a person asks for it")
        RestoredRowFacts.shared.recorder = recorder
        RestoredRowFacts.shared.noteRestored(items.map(\.id))
        for action in [OperationRowAction.viewLog, .copyLog, .revealLog] {
            XCTAssertTrue(action.isAvailable(for: done), "\(action) is on for a row with a saved log")
            XCTAssertFalse(action.isAvailable(for: quit), "\(action) is off for a row saved with no log")
        }
    }

    func testAFailedRowWhoseReportIsGoneHidesRevealFailureReport() async throws {
        let project = try makeProject()
        await saveRow(in: project, finish: { center, id in
            _ = center.fail(id: id, detail: "Trim failed", errorMessage: "bad quality encoding", errorDetail: "stderr")
        })
        let (recorder, items) = await relaunch(project)
        defer {
            recorder.unloadSavedRows(for: project)
            RestoredRowFacts.shared.reset()
        }
        let item = try XCTUnwrap(items.first)
        let report = try XCTUnwrap(item.failureReportURL, "the record keeps the report's file name")
        XCTAssertTrue(OperationRowAction.revealFailureReport.isAvailable(for: item), "no check has run, so the row offers it as before")
        try? FileManager.default.removeItem(at: report) // the Logs folder keeps 50 reports, and this one was pruned
        RestoredRowFacts.shared.noteRestored(items.map(\.id))
        await RestoredRowFacts.shared.waitForChecks()
        XCTAssertFalse(FileManager.default.fileExists(atPath: report.path), "the report is not in this Mac's Logs folder")
        XCTAssertFalse(OperationRowAction.revealFailureReport.isAvailable(for: item))
        XCTAssertTrue(OperationRowAction.copyFailureReport.isAvailable(for: item), "the copy is built from the saved text")

        try FileManager.default.createDirectory(at: report.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("report".utf8).write(to: report)
        defer { try? FileManager.default.removeItem(at: report) }
        RestoredRowFacts.shared.refresh()
        await RestoredRowFacts.shared.waitForChecks()
        XCTAssertTrue(OperationRowAction.revealFailureReport.isAvailable(for: item), "the next check turns it on again")
    }

    func testCopyCLICommandResolvesProjectPathsOnThisMac() async throws {
        let project = try makeProject("Original")
        let command = "lungfish-cli fastq trim \(project.path)/Inputs/reads.fq --output \(project.path)/Analyses/out.fq"
        await saveRow(in: project, command: command, finish: completing())
        let copy = project.deletingLastPathComponent().appendingPathComponent("Copy.lungfish", isDirectory: true)
        try FileManager.default.copyItem(at: project, to: copy)
        let (recorder, items) = await relaunch(copy)
        defer { recorder.unloadSavedRows(for: copy) }
        let item = try XCTUnwrap(items.first, "the saved row travelled with the copy")
        XCTAssertEqual(item.cliCommand, "lungfish-cli fastq trim @/Inputs/reads.fq --output @/Analyses/out.fq")

        let (controller, viewController, _) = try makePanel()
        defer { controller.close() }
        viewController.perform(.copyCLICommand, on: item)
        let root = copy.standardizedFileURL.path
        XCTAssertEqual(pasteboard.string(forType: .string), "lungfish-cli fastq trim \(root)/Inputs/reads.fq --output \(root)/Analyses/out.fq")
        XCTAssertNil(OperationCommandGuard.replaceLine(for: item), "nothing is left to replace, so no line")
    }

    func testRowClearOnARestoredRowStaysGoneInANewCenter() async throws {
        let project = try makeProject()
        await saveRow(in: project, finish: completing())
        let (recorder, items) = await relaunch(project)
        defer { recorder.unloadSavedRows(for: project) }
        let item = try XCTUnwrap(items.first)
        let (controller, viewController, _) = try makePanel()
        defer { controller.close() }
        XCTAssertTrue(OperationRowAction.clear.isAvailable(for: item))
        viewController.perform(.clear, on: item)
        XCTAssertFalse(OperationCenter.shared.items.contains { $0.id == item.id }, "the row is gone from the list")
        recorder.flushSynchronously()

        let next = OperationCenter()
        next.failureReportStore = .temporaryForTesting()
        let relaunched = OperationHistoryRecorder(center: next, store: .temporaryForTesting(), captureDelay: 3_600)
        let restored = await relaunched.restoreSavedRows(for: project, routeContext: route(project))
        XCTAssertEqual(restored, [], "Clear forgot the row, so a new launch does not bring it back")
        XCTAssertEqual(OperationHistoryTestFiles.names(project), [], "its files are deleted")
    }

    func testCopyFailureReportOnARestoredRowReturnsTheSavedContent() async throws {
        let project = try makeProject()
        await saveRow(in: project, finish: { center, id in
            center.log(id: id, level: .error, message: "cannot read /Users/another-person/Desktop/reads.fq")
            _ = center.fail(id: id, detail: "Trim failed", errorMessage: "bad quality encoding",
                            errorDetail: "stderr from /Users/another-person/Desktop/reads.fq")
        })
        let (recorder, items) = await relaunch(project)
        defer {
            recorder.unloadSavedRows(for: project)
            RestoredRowFacts.shared.reset()
        }
        let item = try XCTUnwrap(items.first)
        XCTAssertTrue(item.logEntries.isEmpty, "the saved log is unread")
        RestoredRowFacts.shared.recorder = recorder
        RestoredRowFacts.shared.noteRestored(items.map(\.id))

        let (controller, viewController, _) = try makePanel()
        defer { controller.close() }
        pasteboard.clearContents()
        viewController.perform(.copyFailureReport, on: item)
        await RestoredRowFacts.shared.savedLogAction?.value
        let report = try XCTUnwrap(pasteboard.string(forType: .string), "the copy waited for the saved log")
        XCTAssertTrue(report.hasPrefix("=== Lungfish Operation Failure Report ==="), report)
        XCTAssertTrue(report.contains("Error: bad quality encoding"), report)
        XCTAssertTrue(report.contains("stderr from <external>/reads.fq"), report)
        XCTAssertTrue(report.contains("[ERROR] cannot read <external>/reads.fq"), "the saved log lines are in the report")
        XCTAssertFalse(report.contains("another-person"), "private details stay out of the copy")
    }

    /// The row's own Issue button is the visible way to file an issue. It goes through `perform` like the menus, so a
    /// restored Failed row loads its saved log before the report and the issue are built (H-ROWS-UX SF1).
    func testTheIssueButtonOnARestoredFailedRowLoadsTheSavedLogFirst() async throws {
        let project = try makeProject()
        await saveRow(in: project, finish: { center, id in
            _ = center.fail(id: id, detail: "Trim failed", errorMessage: "bad quality encoding", errorDetail: "stderr")
        })
        let (recorder, items) = await relaunch(project)
        var opened: [URL] = []
        GitHubIssueOpener.openForTesting = { opened.append($0) }
        defer {
            GitHubIssueOpener.openForTesting = nil
            recorder.unloadSavedRows(for: project)
            RestoredRowFacts.shared.reset()
        }
        let item = try XCTUnwrap(items.first)
        XCTAssertTrue(item.logEntries.isEmpty, "the saved log is unread")
        RestoredRowFacts.shared.recorder = recorder
        RestoredRowFacts.shared.noteRestored(items.map(\.id))

        let (controller, _, table) = try makePanel()
        defer { controller.close() }
        let button = try XCTUnwrap(actionButton("operations-open-github-issue-button", for: item.id, in: table))
        XCTAssertFalse(button.isHidden, "a Failed row with no run folder shows Issue")
        XCTAssertTrue(recorder.hasUnreadSavedLog(id: item.id))
        button.performClick(nil)
        await RestoredRowFacts.shared.savedLogAction?.value
        XCTAssertFalse(recorder.hasUnreadSavedLog(id: item.id), "the click loaded the saved log before it built the issue")
        let loaded = try XCTUnwrap(OperationCenter.shared.items.first { $0.id == item.id })
        XCTAssertFalse(loaded.logEntries.isEmpty, "the row holds the saved log lines")
        XCTAssertEqual(opened.count, 1, "the issue opens once, after the log is loaded")
    }
}

// MARK: - An unreadable saved log (H-ROWS-UX SF2)

extension OperationRowActionAccessibilityTests {
    /// A log action that waits for a saved log which cannot be read says so and runs nothing. Copy Failure Report would
    /// otherwise copy a report with no log section, which a person pastes into a bug report as if it were whole.
    func testAnUnreadableSavedLogShowsWordsAndCopiesNothing() async throws {
        let (project, recorder, item) = try await restoreRowWithUnreadableLog()
        defer {
            recorder.unloadSavedRows(for: project)
            RestoredRowFacts.shared.reset()
        }
        let (controller, viewController, _) = try makePanel()
        defer { controller.close() }
        pasteboard.clearContents()
        viewController.perform(.copyFailureReport, on: item)
        await RestoredRowFacts.shared.savedLogAction?.value
        XCTAssertNil(pasteboard.string(forType: .string), "no report is copied without the log it was meant to carry")
        viewController.perform(.copyFailureReport, on: item)
        await RestoredRowFacts.shared.savedLogAction?.value
        XCTAssertNil(pasteboard.string(forType: .string), "a second try says the same and copies nothing")
        let alerts = NSApp.windows.filter { $0.className.contains("AlertPanel") }
        XCTAssertFalse(alerts.isEmpty, "the words are in view as an alert")
        for alert in alerts { // a test leaves no window behind
            alert.orderOut(nil)
            alert.close()
        }
    }

    /// The same refusal when the panel's view is in no window, as when its window is gone before the log load ends. The
    /// words go through `ViewerRefusalSeam` and the drawer holds them, where this once beeped (O116).
    func testAnUnreadableSavedLogShowsWordsWhenThePanelIsInNoWindow() async throws {
        let (project, recorder, item) = try await restoreRowWithUnreadableLog()
        defer {
            recorder.unloadSavedRows(for: project)
            RestoredRowFacts.shared.reset()
        }
        let (controller, viewController, _) = try makePanel()
        defer { controller.close() }
        controller.window?.contentViewController = nil
        XCTAssertNil(viewController.view.window, "the panel is in no window")
        let seam = SavedLogRefusalRecorder()
        ViewerRefusalSeam.$presenter.withValue(seam) { viewController.perform(.copyFailureReport, on: item) }
        await RestoredRowFacts.shared.savedLogAction?.value // the first try waits for the load, which fails
        ViewerRefusalSeam.$presenter.withValue(seam) { viewController.perform(.copyFailureReport, on: item) }
        let words = OperationsPanelFailureReports.readSavedLog(CocoaError(.fileReadUnknown))
        XCTAssertEqual(seam.reports.map(\.body), [words.body, words.body], "each try says so in words, with no beep")
        XCTAssertEqual(RestoredRowFacts.shared.savedLogLine(for: item, inDrawer: true), SavedHistoryWords.unreadableLog)
    }

    /// A restored Failed row whose saved log file is gone. The caller unloads the recorder and resets the facts.
    private func restoreRowWithUnreadableLog() async throws -> (URL, OperationHistoryRecorder, OperationCenter.Item) {
        let project = try makeProject()
        await saveRow(in: project, finish: { center, id in
            _ = center.fail(id: id, detail: "Trim failed", errorMessage: "bad quality encoding", errorDetail: "stderr")
        })
        for name in OperationHistoryTestFiles.names(project) where name.hasSuffix(".log.json") {
            try FileManager.default.removeItem(at: OperationHistoryTestFiles.folder(project).appendingPathComponent(name))
        }
        let (recorder, items) = await relaunch(project)
        let item = try XCTUnwrap(items.first)
        RestoredRowFacts.shared.recorder = recorder
        RestoredRowFacts.shared.noteRestored(items.map(\.id))
        return (project, recorder, item)
    }
}

/// Records the words a refusal would show, so no alert opens and the test reads them.
@MainActor
private final class SavedLogRefusalRecorder: ViewerRefusalPresenting {
    private(set) var reports: [FailureReport] = []
    func present(_ report: FailureReport, in window: NSWindow?) { reports.append(report) }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
