import Foundation
import LungfishIO
import LungfishKit
import LungfishWorkflow

struct CoverageRegionPreview: Sendable {
    let text: String
    let digest: String
    let hasHits: Bool

    @concurrent private static func read(_ directory: URL) async throws -> Self {
        let url = directory.appendingPathComponent("coverage.json")
        guard let record = ProvenanceRecorder.loadEnvelope(from: directory),
              let output = record.outputs.first(where: { ($0.path as NSString).lastPathComponent == "coverage.json" }),
              try ProvenanceFileHasher.sha256(of: url) == output.checksumSHA256 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let report = try JSONDecoder().decode(CoverageRegionWorkflow.Report.self, from: Data(contentsOf: url))
        return Self(text: report.preview, digest: report.alignmentSHA256, hasHits: !report.intervals.isEmpty)
    }

    @MainActor static func run(
        bundle: URL, parameters: [String], route: OperationRouteContext?, transport: CLISubprocessTransport
    ) async throws -> Self {
        let folder = try ProjectTempDirectory.create(prefix: "coverage-preview-", in: nil)
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appendingPathComponent("preview", isDirectory: true)
        let args = ["--bundle", bundle.path, "--output", output.path, "--format", "json"] + parameters
        let start = OperationCenter.shared.begin(
            title: "Preview Coverage Regions", detail: "Measuring uncapped depth", operationType: .mapping,
            targetBundleURL: bundle, cliCommand: OperationCenter.buildCLICommand(subcommand: "bam coverage-regions", args: args),
            routeContext: route, onCancel: { transport.cancel() }
        )
        guard case .started(let id) = start else { throw CancellationError() }
        do {
            _ = try await transport.run(
                arguments: ["bam", "coverage-regions"] + args,
                terminationGracePeriod: CLIProcessLauncher.operationGrace, drainGracePeriod: CLIProcessLauncher.operationDrain,
                isCancelled: { await OperationCenterCLIBridge.isOperationCancelled(id) },
                onEvent: OperationCenterCLIBridge.onEvent(operationID: id)
            )
            let preview = try await read(output)
            guard !OperationCenterCLIBridge.isOperationCancelled(id) else { throw CancellationError() }
            OperationCenterCLIBridge.completeOperation(id, detail: "Preview ready", outputURLs: [])
            return preview
        } catch is CancellationError {
            OperationCenterCLIBridge.acknowledgeCancellation(id)
            throw CancellationError()
        } catch {
            OperationCenterCLIBridge.failOperation(id, detail: error.localizedDescription, fallbackMessage: "Preview failed")
            throw error
        }
    }
}
