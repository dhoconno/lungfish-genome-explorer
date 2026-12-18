// PluginManagerViewModel+OperationBegin.swift - Operations panel registration and CLI launches for Plugin Manager launches
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishKit
import LungfishWorkflow

/// The begin helpers for the pack install and database update launches in the
/// baselined PluginManagerViewModel.swift (finding R4), and the CLI launch each takes
/// (Phase 2.10 lane A52). They live here, not beside their launch sites, so the baselined
/// file does not grow (scripts/ratchets/file-size.sh). Each helper registers its row through
/// `OperationReporting` and calls `launch` only when the row started, so a test
/// can check the row and its command without touching `OperationCenter.shared`.
/// Neither row locks a bundle, so a real `OperationCenter` never refuses them.
extension PluginManagerViewModel {
    /// Registers the plugin pack row for an install or a reinstall and, only when
    /// it starts, calls `launch` with the operation ID. The row locks no bundle.
    ///
    /// The row records `lungfish-cli conda install --pack <pack ID> [--reinstall] --format json`,
    /// the argv the app runs (`CLIManagedToolsRunner.installPack`). A reinstall recreates
    /// the pack's environments instead of installing only what is missing.
    @discardableResult
    static func beginPluginPackOperation(
        pack: PluginPack,
        reinstall: Bool,
        vgBinary: URL? = nil,
        reporter: any OperationReporting = OperationCenter.shared,
        launch: (UUID) -> Void
    ) -> OperationStartResult {
        let result = reporter.begin(
            title: "Plugin Pack: \(pack.name)",
            detail: "\(reinstall ? "Preparing to reinstall" : "Preparing to install") \(pack.name)",
            operationType: .condaPluginPack,
            cliCommand: CLIManagedToolsRunner.installPack(packID: pack.id, reinstall: reinstall, vgBinary: vgBinary).recordedCommand
        )
        switch result {
        case .started(let operationID):
            launch(operationID)
        case .refused:
            break // The panel already shows the refused row. Nothing was launched.
        }
        return result
    }

    /// Registers the database update row and, only when it starts, calls
    /// `launch` with the operation ID. The row locks no bundle and is a
    /// download row.
    ///
    /// The row records `lungfish-cli conda db update <catalog ID> --yes --format json`, the argv the
    /// app runs (`CLIManagedToolsRunner.updateDatabase`). `catalogID` is the resolved
    /// catalog identifier the run hands to `MetagenomicsDatabaseRegistry.updateDatabase`, and the
    /// command calls the same registry method with the same identifier.
    @discardableResult
    static func beginDatabaseUpdateOperation(
        name: String,
        catalogID: String,
        targetVersion: String,
        reporter: any OperationReporting = OperationCenter.shared,
        launch: (UUID) -> Void
    ) -> OperationStartResult {
        let result = reporter.begin(
            title: "Update Database: \(name)",
            detail: "Updating \(name) to \(targetVersion)",
            operationType: .download,
            cliCommand: CLIManagedToolsRunner.updateDatabase(catalogID: catalogID).recordedCommand
        )
        switch result {
        case .started(let operationID):
            launch(operationID)
        case .refused:
            break // The panel already shows the refused row. Nothing was launched.
        }
        return result
    }

    // MARK: - Launches

    /// Installs or reinstalls `pack` (panel decision C4). It runs `conda install --pack` on the
    /// row `operationID`, whose events the row shows, and the caller reads the pack's status
    /// afterwards. A cancel the row acknowledged ends this call without a throw, because the
    /// command put back what it moved aside and the row says Cancelled, where a throw would raise
    /// the failure alert.
    func installPackThroughRoute(
        pack: PluginPack,
        reinstall: Bool,
        vgBinary: URL? = nil,
        operationID: UUID,
        provider: any PluginPackStatusProviding,
        cliURLOverride: URL? = nil
    ) async throws {
        let packID = pack.id
        // The command changed the environments in another process, whatever way it ended, so
        // the status service forgets what it cached before the caller reads the status.
        do {
            _ = try await CLIManagedToolsRunner.launch(
                CLIManagedToolsRunner.installPack(packID: packID, reinstall: reinstall, vgBinary: vgBinary),
                operationID: operationID,
                overlay: { [weak self] message in self?.packProgressMessage[packID] = message },
                cliURLOverride: cliURLOverride
            )
        } catch is CancellationError {
            await provider.invalidateVisibleStatusesCache()
            return
        } catch {
            await provider.invalidateVisibleStatusesCache()
            throw error
        }
        await provider.invalidateVisibleStatusesCache()
    }

    /// Updates the database `catalogID` (panel decision C10). It runs `conda db update` on the row
    /// `operationID` and reloads the registry from disk afterwards, because the command saved the
    /// manifest in another process. A cancel throws `CancellationError`, which the caller does not
    /// report as a failure.
    func updateDatabaseThroughRoute(
        catalogID: String,
        operationID: UUID,
        registry: MetagenomicsDatabaseRegistry = .shared,
        cliURLOverride: URL? = nil,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws {
        _ = try await CLIManagedToolsRunner.launch(
            CLIManagedToolsRunner.updateDatabase(catalogID: catalogID),
            operationID: operationID,
            progress: progress,
            cliURLOverride: cliURLOverride
        )
        try await registry.reloadFromDisk()
    }
}
