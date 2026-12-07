// OperationsPanelViewController+SavedWords.swift - The words of a project's saved Operations list (plan H14)
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Combine
import LungfishKit

/// The words of the saved Operations list. Each line shows in view, in the footer or in the row's drawer, since a help tag
/// is never the only home of a refusal or a failure (`docs/design/design-system/README.md`, Where words go, place 1).
enum SavedHistoryWords {
    static let readOnly = "This project is read-only, so this list is not saved."
    static let saveFailed = "Lungfish could not save this list in the project. Check that the disk is connected and not full."
    static let loadingLog = "Loading the saved log…"
    static let unreadableLog = "Lungfish could not read the saved log for this operation."
    static let noLog = "No log output was captured."
    static let stays = "This row stays until you remove its partial output."
    static let resultGone = "The result is no longer in the project."
    static let reportPruned = "The failure report is no longer in Lungfish's Logs folder."
    static let timeNotRecorded = "Time not recorded"

    /// The info button beside the drawer's log. It names each form the sanitizer leaves in a saved log (`PortablePath`,
    /// `PortablePath+ShareableText`) and the limit its report names.
    static let aboutSavedLogs = LungfishHelpContent.HelpItem(
        id: "operations.savedLogs",
        summary: "What the words in angle brackets in a saved log mean.",
        detail: "Lungfish saves each row's log in the project, so the list comes back when you open the project again and travels "
            + "with a copy, and private details are removed so the project can be shared. Each removed detail is replaced by a "
            + "word. @/ stands for the project folder, so @/Analyses/out.bam is a file inside this project, and Lungfish turns it "
            + "back into a real path on this Mac. <external> is a file outside the project, kept as its file name only. "
            + "<workspace> is a scratch folder of a run, <bundle> is a bundle folder, <tool-root> is the folder of Lungfish's "
            + "installed tools and <storage-root> is its storage folder. <volume> is the name of a disk, <account> is the name of "
            + "a user account and <host> is the name of a computer. <redacted> is a key, a token or a password. Only an @/ path "
            + "can be turned back into a path, so replace any other word in angle brackets yourself before you run a copied "
            + "command. Lungfish removes only what it can recognize. Free text a tool printed, such as a sample name, an accession, "
            + "a server reply or a person's name, stays as it was, and so does a password printed on its own, so read a log before "
            + "you share the project.",
        audience: .benchScientist
    )
}

extension Notification.Name {
    /// Posted when ``RestoredRowFacts/recorder`` is set, so an open panel reads its project's save state again.
    static let restoredRowFactsRecorderChanged = Notification.Name("restoredRowFactsRecorderChanged")
}

// MARK: - The save state in the footer (S2, UX U-O1)

extension OperationsPanelViewController {
    static let saveStateLineIdentifier = "operations-save-state-line"

    /// Puts the save state line in the footer, left of Clear Completed. The panel of one project shows it while that
    /// project's list is read-only or a save failed. It shows nothing while saving works, and nothing in the All projects panel.
    func installSaveStateLine(beside button: NSButton) {
        let line = NSTextField(wrappingLabelWithString: "")
        line.setAccessibilityIdentifier(Self.saveStateLineIdentifier)
        line.font = .systemFont(ofSize: 11)
        line.maximumNumberOfLines = 2
        line.isSelectable = true
        line.isHidden = true
        line.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 12),
            line.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -12),
            line.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
        ])
        let center = NotificationCenter.default
        center.publisher(for: .operationHistorySaveStateChanged)
            .merge(with: center.publisher(for: .restoredRowFactsRecorderChanged))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.refreshSaveStateLine() } }
            .store(in: &cancellables)
        refreshSaveStateLine()
    }

    func refreshSaveStateLine() {
        guard let line = footerView.subviews.first(where: { $0.accessibilityIdentifier() == Self.saveStateLineIdentifier }) as? NSTextField
        else { return }
        var words: String?
        if let project = scope.projectURL, let state = RestoredRowFacts.shared.recorder?.saveState(for: project) {
            switch state {
            case .saving: words = nil
            case .readOnly: words = SavedHistoryWords.readOnly
            case .failed: words = SavedHistoryWords.saveFailed
            }
        }
        line.stringValue = words ?? ""
        line.textColor = words == SavedHistoryWords.saveFailed ? .lungfishDanger : .secondaryLabelColor
        line.isHidden = words == nil
    }

    // MARK: - The drawer's saved log

    /// Reads the saved log of the selected restored row the first time the drawer shows it, and shows the row again once
    /// the read ends. While it reads the drawer says so, and when it cannot be read the drawer says that.
    func startSavedLogLoad(for item: OperationCenter.Item?) {
        guard let item, !inspector.isHidden, let load = RestoredRowFacts.shared.savedLogLoad(for: item.id), load.isNew else { return }
        let id = item.id
        RestoredRowFacts.shared.savedLogAction = Task { @MainActor [weak self] in
            _ = await load.task.value
            self?.reloadRows(for: [id])
            self?.refreshInspector()
        }
    }

    // MARK: - Cells

    /// The time cell. A row that ended with no finish time reads "Time not recorded", never "Ran" with now minus its start.
    static func timeCellText(for item: OperationCenter.Item, at now: Date) -> String {
        if item.state.hasEnded, item.finishedAt == nil { return SavedHistoryWords.timeNotRecorded }
        let elapsed = (item.finishedAt ?? now).timeIntervalSince(item.startedAt)
        let prefix = item.state.isActive ? "Elapsed" : item.state == .completed ? "Took" : "Ran"
        return "\(prefix) \(formatElapsedTime(elapsed))"
    }

    /// The Results button's help tag. It repeats the drawer's line for a gone result and is never its only home.
    static func resultsToolTip(for item: OperationCenter.Item, enabled: Bool) -> String {
        if enabled { return "Show this operation’s results in the main viewer" }
        return OperationResultNavigation.resultIsGone(item)
            ? SavedHistoryWords.resultGone : "Results become available when the operation saves a viewable result"
    }
}

// MARK: - The drawer's lines

extension OperationsLogInspector {
    /// The lines the drawer shows under the row's latest line, each true of this row now. A row that holds its run folder
    /// stays until the person removes it, a result deleted from the project and a failure report pruned from the Logs
    /// folder are said in place (R-UX-CLEAR item 3, UX U-O2, H14).
    static func rowNotes(for item: OperationCenter.Item?) -> [String] {
        guard let item else { return [] }
        var lines: [String] = []
        if OperationRowAction.removePartialOutput.isAvailable(for: item) { lines.append(SavedHistoryWords.stays) }
        if OperationResultNavigation.resultIsGone(item) { lines.append(SavedHistoryWords.resultGone) }
        if item.state == .failed, item.failureReportURL != nil,
           RestoredRowFacts.shared.facts(for: item.id)?.reportExists == false {
            lines.append(SavedHistoryWords.reportPruned)
        }
        return lines
    }
}
