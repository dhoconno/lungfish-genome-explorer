// SPDX-License-Identifier: MIT
import AppKit
import LungfishIO
import LungfishKit
import LungfishOperations
import LungfishPangenomeUI
import LungfishWorkflow

extension MainSplitViewController {
    /// Bind the command to the initiating project, independent of what is displayed.
    func startPangenomeMapping(_ job: PangenomeReadMapping, route: OperationRouteContext?) {
        Task { @MainActor [weak self] in
            do {
                _ = try await CondaManager.shared.verifiedVGURL()
                guard let self else { return }
                guard self.projectSession.projectURL?.standardizedFileURL == job.project,
                      !self.projectSession.isFilesystemUnavailable, !self.projectSession.isReadOnlyRecommended else {
                    throw PanError("Reopen the original project with write access to save a mapping.")
                }
                self.runPangenomeMapping(job, route: route)
            } catch {
                guard let window = self?.view.window else { return }
                let alert = NSAlert()
                alert.messageText = "Unable to map reads"
                alert.informativeText = error.localizedDescription
                alert.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    static func beginPangenomeMapping(
        _ job: PangenomeReadMapping, route: OperationRouteContext?,
        reporter: any OperationReporting = OperationCenter.shared, onCancel: @escaping @Sendable () -> Void
    ) -> UUID? {
        let result = reporter.begin(
            title: "Map Reads to Pangenome", detail: job.sample, operationType: .mapping,
            targetBundleURL: job.graph, additionalLockedBundleURLs: job.reads,
            cliCommand: CLIMSAActionCommandBuilder.displayCommand(arguments: job.arguments),
            routeContext: route,
            onCancel: onCancel)
        guard case .started(let id) = result else { return nil }
        return id
    }

    private func runPangenomeMapping(_ job: PangenomeReadMapping, route: OperationRouteContext?) {
        let transport = CLISubprocessTransport(cliURLOverride: nil)
        guard let id = Self.beginPangenomeMapping(job, route: route, onCancel: { transport.cancel() }) else { return }
        OperationCenter.shared.log(id: id, level: .info, message: "Giraffe will map against the entire imported graph.")
        Task { [weak self] in
            do {
                let output = try await transport.run(
                    arguments: job.arguments,
                    terminationGracePeriod: CLIProcessLauncher.operationGrace,
                    drainGracePeriod: CLIProcessLauncher.operationDrain,
                    isCancelled: { await OperationCenterCLIBridge.isOperationCancelled(id) },
                    onEvent: OperationCenterCLIBridge.onEvent(operationID: id))
                guard let path = output.outputs.first, !path.isEmpty else {
                    throw PanError("The mapping did not return a saved result.")
                }
                OperationCenterCLIBridge.completeOperation(id, detail: "Saved read mapping",
                    outputURLs: [URL(fileURLWithPath: path, isDirectory: true)], committed: true)
                if let self, self.projectSession.projectURL?.standardizedFileURL == job.project,
                   let model = self.inspectorController.viewModel.pangenome,
                   model.bundleURL.standardizedFileURL == job.graph {
                    model.reloadMappings()
                }
            } catch is CancellationError {
                OperationCenterCLIBridge.acknowledgeCancellation(id)
            } catch {
                OperationCenterCLIBridge.failOperation(id, detail: error.localizedDescription,
                    fallbackMessage: "Pangenome mapping failed")
            }
        }
    }
}
