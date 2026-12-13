import Foundation
import LungfishIO
import LungfishWorkflow

@MainActor
enum ReportExportRunner {
    enum Failure: LocalizedError {
        case refused, missingOutput, tooLarge
        var errorDescription: String? {
            switch self {
            case .refused: "A selected file is in use. See Operations for details."
            case .missingOutput: "The export did not report a saved file."
            case .tooLarge: "This selection is too large for one command. Reduce the selection or export all shown rows."
            }
        }
    }

    static func run(commandFor arguments: [String]) -> String {
        OperationCenter.buildCLICommand(subcommand: "bundle export-report", args: arguments)
    }

    static func run(arguments: [String], title: String, source: URL, output: URL, locks: [URL]) async throws -> URL {
        guard arguments.reduce(0, { $0 + $1.utf8.count + 1 }) < 128 * 1024 else { throw Failure.tooLarge }
        let project = ProjectTempDirectory.findProjectRoot(output) ?? ProjectTempDirectory.findProjectRoot(source)
        let transport = CLISubprocessTransport()
        let start = OperationCenter.shared.begin(
            title: "Export Report", detail: title, operationType: .export,
            targetBundleURL: output, additionalLockedBundleURLs: locks,
            cliCommand: run(commandFor: arguments),
            routeContext: OperationRouteContext(projectURL: project, windowStateScopeID: nil),
            onCancel: { transport.cancel() }
        )
        guard case .started(let id) = start else { throw Failure.refused }
        do {
            let result = try await transport.run(
                arguments: ["bundle", "export-report"] + arguments,
                terminationGracePeriod: CLIProcessLauncher.operationGrace,
                drainGracePeriod: CLIProcessLauncher.operationDrain, completionOutlivesCancel: true,
                isCancelled: { await OperationCenterCLIBridge.isOperationCancelled(id) },
                onEvent: OperationCenterCLIBridge.onEvent(operationID: id)
            )
            let urls = result.outputs.map { URL(fileURLWithPath: $0) }
            guard let saved = urls.first else { throw Failure.missingOutput }
            OperationCenterCLIBridge.completeOperation(id, detail: "Saved report", outputURLs: urls, committed: true)
            return saved
        } catch is CancellationError {
            OperationCenterCLIBridge.acknowledgeCancellation(id)
            throw CancellationError()
        } catch {
            OperationCenterCLIBridge.failOperation(id, detail: error.localizedDescription, fallbackMessage: "Export failed")
            throw error
        }
    }
}
