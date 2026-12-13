import ArgumentParser
import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

extension SRADownloadSubcommand {
    func runArchiveRefresh(in bundle: URL) async throws {
        let eventsOn = globalOptions.outputFormat == .json
        let events = CLIEventEmitter(enabled: eventsOn) { printEventLine($0) }
        events.emitStart("Refreshing archive metadata for \(accession)")
        events.emitProgress(0.1, message: "Looking up public records")
        let pending = PendingTaskCancel<Result<URL, Error>>()
        let termination = SIGTERMCancellation(cancelling: pending, secondSignalEndsProcess: true)
        let task = Task<Result<URL, Error>, Never> {
            do {
                let loader = await Self.makeService().archiveLoader
                let url = try await refreshArchive(in: bundle, using: loader) { message in
                    events.emitLog(.warning, message)
                    printHumanLine(message, eventsOn: eventsOn)
                }
                return .success(url)
            } catch {
                return .failure(error)
            }
        }
        pending.attach(task)
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        termination.end()
        switch result {
        case .success(let url):
            events.emitComplete(outputs: [url.path], artifacts: [], message: "Saved archive metadata")
            if !globalOptions.quiet { printHumanLine(url.path, eventsOn: eventsOn) }
        case .failure(let error):
            let message = error is CancellationError ? "Refresh cancelled." : error.localizedDescription
            events.emitFailed(message)
            printHumanLine(message, eventsOn: eventsOn)
            throw error is CancellationError ? CLIExitCode.cancelled.exitCode : CLIExitCode.failure.exitCode
        }
    }

    /// A refresh adds a directory containing its manifest and signed record.
    /// The import record and earlier snapshots remain byte-for-byte unchanged.
    func refreshArchive(
        in bundle: URL, using loader: SRAArchiveLoader, warn: (String) -> Void = { _ in }
    ) async throws -> URL {
        let clock = ProvenanceRunClock()
        guard FASTQBundle.isBundleURL(bundle) else { throw ValidationError("Choose an existing FASTQ bundle.") }
        let catalog = try SRAArchive.catalog(in: bundle)
        let history = catalog.entries
        for issue in catalog.unavailable { warn("Skipped unreadable archive entry — " + issue) }
        let fastq = FASTQBundle.resolvePrimaryFASTQURL(for: bundle)
        let metadata = try fastq.flatMap { try FASTQMetadataStore.loadIfPresent(for: $0) }
        let ids = Set(history.map(\.run) + [metadata?.sraRunInfo?.accession, metadata?.enaReadRecord?.runAccession].compactMap { $0 })
        guard ids == [accession] else {
            throw ValidationError("The stored run identifier is missing or does not match \(accession).")
        }
        let inputs: [URL]
        if let prior = history.first {
            inputs = [try prior.manifestURL(in: bundle)]
        } else if let fastq {
            inputs = [FASTQMetadataStore.metadataURL(for: fastq)]
        } else {
            throw ValidationError("The bundle has no archive metadata.")
        }
        let capture = try await loader.capture(run: accession, summary: metadata?.sraRunInfo, enaRecord: metadata?.enaReadRecord)
        guard capture.manifest.records.contains(where: { $0.status == .present }) else {
            throw ValidationError("No public records were returned. Earlier metadata is unchanged.")
        }
        let warning = capture.manifest.partial ? "Some records were unavailable. Earlier snapshots are retained." : nil
        if let warning { warn(warning) }
        let parent = try SRAArchive.checked("Archive/snapshots", in: bundle)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let stage = parent.appendingPathComponent(".refresh-\(UUID().uuidString)", isDirectory: true)
        let final = parent.appendingPathComponent(capture.manifest.id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: stage) }
        let files = try capture.save(in: bundle, stagingManifestIn: stage)
        let tool = CLICommandIdentity.executableName
        var command = [tool, "fetch", "sra", "download", accession, "--refresh-metadata", bundle.path,
                       "--format", globalOptions.outputFormat.rawValue]
        if globalOptions.quiet { command.append("--quiet") }
        try Task.checkCancellation()
        try await CLIProvenanceSupport.recordSingleStepRun(
            name: "Refresh Archive Metadata",
            parameters: ["accession": .string(accession), "bundle": .string(bundle.path)],
            defaults: ["archiveMetadataVersion": .integer(1), "providers": .string("NCBI,ENA")],
            resolved: ["archiveMetadataPartial": .boolean(capture.manifest.partial)],
            toolName: tool, toolVersion: WorkflowRun.currentAppVersion, command: command,
            inputs: inputs.map { ProvenanceRecorder.fileRecord(url: $0, role: .input) },
            outputs: files.map { ProvenanceRecorder.fileRecord(url: $0, role: .output) },
            exitCode: 0, wallTime: clock.elapsed, stderr: warning, status: .completed,
            outputDirectory: stage, writeFileSidecars: false,
            envelopeTransform: { $0.relocated(from: stage, to: final) }
        )
        try Task.checkCancellation()
        _ = try PortableRename.exclusive(stage, to: final)
        return final.appendingPathComponent("manifest.json")
    }
}
