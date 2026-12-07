// OperationsPanelViewController+RestoredRows.swift - Row actions on rows that came back from a project's saved list
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishCore
import LungfishKit

// MARK: - The command guard

/// What a recorded command must be before the panel offers it for a Terminal (SWIFT O1).
///
/// A saved list travels in a copy of the project, so a row can come from another person and its command text can be
/// crafted. The `lungfish-cli ` prefix alone lets `lungfish-cli x; curl ... | sh` through. This guard reads the
/// command the way a shell does, with single quotes, double quotes and backslashes, and refuses the first thing
/// outside quotes that makes the shell run or write something else. It reads the text by Unicode scalar, as a shell
/// does, because a combining mark would otherwise join a quote into one `Character`. It is a pure function of the
/// text, so it is the same for every surface that asks ``OperationRowAction/copyCLICommand``.
enum OperationCommandGuard {
    /// The words the sanitizer leaves where it removed a private detail. A placeholder is no redirect, so its angle
    /// brackets pass. The guard reads them as one word.
    static let placeholders: [String] = [
        PortablePath.externalPlaceholder, PortablePath.workspacePlaceholder, PortablePath.bundlePlaceholder,
        PortablePath.toolRootPlaceholder, PortablePath.storageRootPlaceholder, PortablePath.volumePlaceholder,
        PortablePath.accountPlaceholder, PortablePath.hostPlaceholder, PortablePath.redactedPlaceholder,
    ]

    /// The line the drawer shows beside Command when the copy still holds a placeholder (UX U-O6).
    static let replaceLine = "This command names files outside the project. Replace each <external> or <redacted> part before you run it."

    private enum Quote { case none, single, double }

    /// True when the text holds no control character, no unquoted `;`, `|`, `&`, backtick, `<`, `>`, `(` or `)`, no
    /// `$` that is neither escaped nor inside single quotes, and every quote closes. An angle bracket that starts a
    /// placeholder is part of that word.
    static func isSafeToPaste(_ command: String) -> Bool {
        let characters = Array(command.unicodeScalars)
        var quote = Quote.none
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if isControl(character) { return false }
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            switch quote {
            case .single:
                if character == "'" { quote = .none }
            case .double:
                switch character {
                case "\"": quote = .none
                case "\\":
                    if let next, isControl(next) { return false }
                    index += 1
                case "`": return false
                case "$": return false // an unescaped $ can start ${(e)...} (zsh) or ${v@P} (bash 4.4+), which run text again
                default: break
                }
            case .none:
                switch character {
                case "'": quote = .single
                case "\"": quote = .double
                case "\\":
                    if let next, isControl(next) { return false }
                    index += 1
                case ";", "|", "&", "`", "(", ")": return false
                case "$": return false // no variable, substitution or expansion flag outside single quotes; `=(` is refused by `(`
                case "<", ">":
                    guard let placeholder = placeholders.first(where: { startsWith(characters, at: index, $0) }) else { return false }
                    index += placeholder.unicodeScalars.count - 1
                default: break
                }
            }
            index += 1
        }
        return quote == .none
    }

    /// A line break or any other control character but a tab, which a terminal would take as input or as a key.
    private static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value < 0x20 && scalar != "\t") || scalar.value == 0x7F || scalar.value == 0x85
            || scalar == "\u{2028}" || scalar == "\u{2029}"
    }

    private static func startsWith(_ scalars: [Unicode.Scalar], at index: Int, _ literal: String) -> Bool {
        let wanted = Array(literal.unicodeScalars)
        return index + wanted.count <= scalars.count && Array(scalars[index ..< index + wanted.count]) == wanted
    }

    /// The command as the clipboard gets it: its `@/` paths turned into this Mac's paths for the row's project. A
    /// resolved text the guard refuses (a project folder whose name holds a shell word) is never copied, and the
    /// stored text, which passed, is copied instead.
    static func copyableCommand(_ command: String, projectURL: URL?) -> String {
        guard let projectURL, PortablePath.mayContainPlaceholder(command) else { return command }
        let managed = PortablePath.defaultManagedRoots
        let context = PortablePath.Context(
            projectURL: projectURL.standardizedFileURL, toolRootURL: managed.toolRoot, storageRootURL: managed.storageRoot
        )
        let resolved = PortablePath.resolve(text: command, context: context)
        return isSafeToPaste(resolved) ? resolved : command
    }

    /// ``replaceLine`` when the item offers Copy CLI Command and its stored text holds `<external>` or `<redacted>`.
    ///
    /// The drawer asks on every refresh, on the main actor, so this reads the stored text alone. Nothing on this Mac
    /// resolves those two words, so every copy still holds them. Resolving the paths first would read the storage
    /// config from disk and check the files of a `<workspace>/` span (SWIFT SF1).
    @MainActor
    static func replaceLine(for item: OperationCenter.Item) -> String? {
        guard OperationRowAction.copyCLICommand.isAvailable(for: item), let command = item.cliCommand else { return nil }
        let neverResolve = [PortablePath.externalPlaceholder, PortablePath.redactedPlaceholder]
        return neverResolve.contains(where: { command.contains($0) }) ? replaceLine : nil
    }
}

// MARK: - What the panel knows about a restored row

/// What the panel keeps about the rows that came back from a project's saved list, beyond their items.
///
/// An item carries no flag for "restored" and no word about the disk. This holds both, so ``OperationRowAction`` stays
/// the one place that says which commands apply (SWIFT R9: the disk is read off the main actor, at load and when the
/// rows or the selection change, and the answers are cached, so menu validation never touches it). A row with no
/// entry behaves as it always did.
///
/// The app sets ``recorder`` where it creates the recorder and calls ``noteRestored(_:)`` with the ids
/// `OperationHistoryRecorder.restoreSavedRows(for:routeContext:)` returns.
@MainActor
final class RestoredRowFacts {
    static let shared = RestoredRowFacts()

    struct Facts: Equatable, Sendable {
        var reportExists = true
        var outputsExist = true
        var replaySourceExists = true
    }

    private struct Probe: Sendable {
        let id: UUID
        let report: URL?
        let outputs: [URL]
        let replaySource: URL?
    }

    /// The recorder that restored the rows, which knows whether a row's saved log is still unread. Setting it tells every
    /// open panel, which reads its project's save state from it.
    var recorder: OperationHistoryRecorder? {
        didSet { NotificationCenter.default.post(name: .restoredRowFactsRecorderChanged, object: self) }
    }
    /// Told, on the main actor, which rows an answer changed. The open panel reloads them.
    var onChange: (@MainActor (Set<UUID>) -> Void)?
    /// The log or report action waiting for a saved log to load. A test awaits its value.
    var savedLogAction: Task<Void, Never>?
    private(set) var restoredIDs: Set<UUID> = []
    private var facts: [UUID: Facts] = [:]
    private var probeTask: Task<Void, Never>?
    /// Rows whose saved log could not be taken, because the file is missing, over its cap or of another version.
    private(set) var unreadableLogs: Set<UUID> = []
    private var logLoads: [UUID: Task<Bool, Never>] = [:]

    func facts(for id: UUID) -> Facts? { facts[id] }

    /// Whether the row came back with a saved log that has not been read yet. A read log is in the item's lines.
    func hasSavedLog(_ id: UUID) -> Bool { recorder?.hasUnreadSavedLog(id: id) ?? false }

    /// The task reading a row's saved log, started by the first caller (`isNew`), or nil when the row has no unread log and
    /// none loads. It ends true when the row took the log. A log that cannot be taken marks the row unreadable.
    func savedLogLoad(for id: UUID) -> (task: Task<Bool, Never>, isNew: Bool)? {
        if let running = logLoads[id] { return (running, false) }
        guard let recorder, recorder.hasUnreadSavedLog(id: id) else { return nil }
        let task = Task { @MainActor [weak self] in
            let took = await recorder.loadSavedLog(id: id)
            self?.logLoads[id] = nil
            if !took { self?.unreadableLogs.insert(id) }
            return took
        }
        logLoads[id] = task
        return (task, true)
    }

    /// The words a restored row shows in place of a log line (H14, UX U-O5): while its saved log loads, when it cannot be
    /// read and when it holds no lines. The row's cell shows nothing while the log is unread, since nothing loads for a row
    /// whose drawer is closed. Nil for a live row and for a row that holds lines.
    func savedLogLine(for item: OperationCenter.Item, inDrawer: Bool) -> String? {
        guard restoredIDs.contains(item.id), item.logEntries.isEmpty else { return nil }
        if logLoads[item.id] != nil || recorder?.hasUnreadSavedLog(id: item.id) == true {
            return inDrawer ? SavedHistoryWords.loadingLog : ""
        }
        return unreadableLogs.contains(item.id) ? SavedHistoryWords.unreadableLog : SavedHistoryWords.noLog
    }

    /// Marks rows as restored and checks what each still has on disk.
    func noteRestored(_ ids: [UUID], items: [OperationCenter.Item] = OperationCenter.shared.items) {
        restoredIDs.formUnion(ids)
        refresh(items: items)
    }

    /// Checks, off the main actor, whether each ended restored row still has its report, outputs and replay source.
    func refresh(items: [OperationCenter.Item] = OperationCenter.shared.items) {
        let probes = items.filter { restoredIDs.contains($0.id) && !$0.state.isActive && $0.state != .waiting }.map {
            Probe(id: $0.id, report: $0.failureReportURL, outputs: $0.outputURLs + $0.bundleURLs,
                  replaySource: WorkflowOperationsWindowController.replaySourceBundleURL(for: $0))
        }
        guard !probes.isEmpty else { return }
        probeTask?.cancel()
        probeTask = Task { [weak self] in
            let answers = await Self.check(probes)
            guard !Task.isCancelled, let self else { return }
            self.apply(answers)
        }
    }

    /// Waits for the check a call of ``refresh(items:)`` started. For tests.
    func waitForChecks() async { await probeTask?.value }

    /// Forgets every row and the recorder. For tests.
    func reset() {
        probeTask?.cancel()
        savedLogAction?.cancel()
        probeTask = nil
        savedLogAction = nil
        logLoads.values.forEach { $0.cancel() }
        logLoads = [:]
        unreadableLogs = []
        recorder = nil
        onChange = nil
        restoredIDs = []
        facts = [:]
    }

    private func apply(_ answers: [UUID: Facts]) {
        let changed = Set(answers.filter { facts[$0.key] != $0.value }.keys)
        for (id, value) in answers { facts[id] = value }
        if !changed.isEmpty { onChange?(changed) }
    }

    @concurrent nonisolated private static func check(_ probes: [Probe]) async -> [UUID: Facts] {
        let fileManager = FileManager.default
        var answers: [UUID: Facts] = [:]
        for probe in probes {
            var facts = Facts()
            if let report = probe.report { facts.reportExists = fileManager.fileExists(atPath: report.path) }
            if !probe.outputs.isEmpty { facts.outputsExist = probe.outputs.contains { fileManager.fileExists(atPath: $0.path) } }
            if let source = probe.replaySource { facts.replaySourceExists = fileManager.fileExists(atPath: source.path) }
            answers[probe.id] = facts
        }
        return answers
    }
}

// MARK: - The panel's side

extension OperationsPanelViewController {
    /// Reloads a row and the drawer when a check of the disk changes what its commands offer.
    func connectRestoredRowFacts() {
        RestoredRowFacts.shared.onChange = { [weak self] ids in
            self?.reloadRows(for: ids)
            self?.refreshInspector()
        }
        RestoredRowFacts.shared.refresh(items: items)
    }

    /// Copy CLI Command: the stored text with its `@/` paths resolved for this Mac. A placeholder that cannot resolve
    /// stays in the copy, and the drawer says to replace it.
    func copyCLICommand(for item: OperationCenter.Item) {
        guard let command = item.cliCommand else { return }
        pasteboard.clearContents()
        pasteboard.setString(OperationCommandGuard.copyableCommand(command, projectURL: item.routeContext?.projectURL), forType: .string)
    }

    /// A log or report action on a restored row whose saved log is unread loads the log first, then runs again on the
    /// row that took it. Returns true when it deferred the action.
    func deferForSavedLog(_ action: OperationRowAction, on item: OperationCenter.Item) -> Bool {
        let readsLog: Set<OperationRowAction> = [.copyLog, .viewLog, .revealLog, .copyFailureReport, .openGitHubIssue]
        let facts = RestoredRowFacts.shared
        guard readsLog.contains(action) else { return false }
        // A log that could not be read is said so, and the action does not run: a failure report with no log section would
        // be pasted into a bug report as if it were whole (H-ROWS-UX SF2).
        if facts.unreadableLogs.contains(item.id), item.logEntries.isEmpty {
            presentUnreadableSavedLog(for: item.id)
            return true
        }
        guard let load = facts.savedLogLoad(for: item.id) else { return false }
        facts.savedLogAction = Task { @MainActor [weak self] in
            let took = await load.task.value
            guard let self, let loaded = OperationCenter.shared.items.first(where: { $0.id == item.id }) else { return }
            if took {
                self.perform(action, on: loaded)
            } else {
                self.presentUnreadableSavedLog(for: item.id)
            }
        }
        return true
    }

    /// Says that a saved log cannot be read and that the command did not run. The alert sits on the panel's window, or on
    /// the key window when the panel is in none, through `ViewerRefusalSeam`, which a test reads in place of an alert. It
    /// never beeps, since the owner hears no audio (O116). The row and the drawer hold the same words
    /// (`RestoredRowFacts.savedLogLine`), so they stay in view with the row after the alert is gone, or when no window
    /// could take one.
    private func presentUnreadableSavedLog(for id: UUID) {
        ViewerRefusalSeam.present(OperationsPanelFailureReports.readSavedLog(CocoaError(.fileReadUnknown)), in: view.window)
        reloadRows(for: [id])
        refreshInspector()
    }

    /// Shows or hides the line beside the drawer's Command label for the selected row, and checks the disk again for
    /// the restored rows. The line is its own text field in the inspector's stack, so it is in view with the command.
    func updateCommandNote(for item: OperationCenter.Item?) {
        RestoredRowFacts.shared.refresh(items: items)
        let text = item.flatMap { OperationCommandGuard.replaceLine(for: $0) }
        guard let note = commandNote(creating: text != nil) else { return }
        note.stringValue = text ?? ""
        note.isHidden = text == nil
    }

    private func commandNote(creating: Bool) -> NSTextField? {
        let identifier = "operations-inspector-command-note"
        if let existing = Self.descendant(of: inspector, matching: { $0.accessibilityIdentifier() == identifier }) as? NSTextField {
            return existing
        }
        guard creating,
              let label = Self.descendant(of: inspector, matching: { ($0 as? NSTextField)?.stringValue == "Command" }),
              let stack = label.superview as? NSStackView,
              let position = stack.arrangedSubviews.firstIndex(of: label) else { return nil }
        let note = NSTextField(wrappingLabelWithString: "")
        note.setAccessibilityIdentifier(identifier)
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.maximumNumberOfLines = 3
        note.isSelectable = true
        note.isHidden = true
        note.setContentCompressionResistancePriority(.required, for: .vertical)
        stack.insertArrangedSubview(note, at: position + 1)
        note.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return note
    }

    private static func descendant(of view: NSView, matching match: (NSView) -> Bool) -> NSView? {
        for child in view.subviews {
            if match(child) { return child }
            if let found = descendant(of: child, matching: match) { return found }
        }
        return nil
    }
}
