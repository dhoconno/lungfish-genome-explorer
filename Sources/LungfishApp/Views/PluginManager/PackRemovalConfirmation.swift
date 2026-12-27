// PackRemovalConfirmation.swift - Confirm the optional pack and its tool environments
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import AppKit
import LungfishWorkflow

extension PluginManagerViewModel {
    /// Only the explicit destructive choice authorizes removal. A refresh or storage
    /// move while the sheet is open must not redirect that choice to different tools.
    func requestPackRemoval(
        _ pack: PluginPack,
        present: @MainActor (NSAlert) async -> NSApplication.ModalResponse = { alert in
            guard let window = NSApp.keyWindow, window.windowController is PluginManagerWindowController,
                  window.attachedSheet == nil else { return .cancel }
            alert.applyLungfishBranding()
            return await alert.beginSheetModal(for: window)
        }
    ) async {
        guard canRequestRemoval(of: pack) else { return }
        let root = condaManager.rootPrefix
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove the \(pack.name) pack?"
        // Use the installer's environment names. Several tools can share one
        // environment, and some names differ from the package name.
        alert.informativeText = "Lungfish will delete these tool environments from managed storage if installed."
            + "\n\n" + pack.installEnvironmentNames.joined(separator: ", ")
            + "\n\nYour projects, saved results, databases and cached downloads will stay in place. "
            + "Other packs that use these tools may need repair. Install the pack again to restore its tools."
        let remove = alert.addButton(withTitle: "Remove Pack")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"

        guard await present(alert) == .alertFirstButtonReturn, !Task.isCancelled,
              root == condaManager.rootPrefix, canRequestRemoval(of: pack) else { return }
        removePack(pack)
    }

    private func canRequestRemoval(of pack: PluginPack) -> Bool {
        !pack.isRequiredBeforeLaunch && !pack.installEnvironmentNames.isEmpty
            && !installingPacks.contains(pack.id) && !isDependencyReconciliationRunning
            && optionalPackStatuses.contains { $0.pack == pack && $0.state == .ready }
    }
}
