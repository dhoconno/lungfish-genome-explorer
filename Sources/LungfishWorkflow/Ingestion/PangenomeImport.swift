// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import CryptoKit
import Darwin
import Foundation
import LungfishCore
import LungfishIO

/// Shared by the native import action and the CLI. Publish the snapshot and
/// its receipt together, even when a competing import takes the first name.
package enum PangenomeImport {
    package static func command(source: URL, project: URL) -> [String] {
        ["lungfish-cli", "import", "pangenome", source.path, "--project", project.path, "--format", "json"]
    }

    package static func run(source: URL, project: URL) throws -> URL {
        try run(source: source, project: project, writer: ProvenanceWriter())
    }

    static func run(source: URL, project: URL, writer: ProvenanceWriter) throws -> URL {
        let clock = ProvenanceRunClock()
        try Task.checkCancellation()
        guard source.isFileURL, !source.pathComponents.contains(".."), !source.path.contains("\0") else {
            throw PanError("Choose a local pangenome source.")
        }
        let argv = command(source: source, project: project)
        let metadata = try bundleMetadata(source)
        let inputURL = metadata.isEmpty ? source : source.appendingPathComponent("dataset.pan")
        let inputSize = try regularFileSize(inputURL)
        return try PangenomeBundle.importFile(source, into: project) { stage, destination, document, annotations in
            // Data hashes were computed by the parser over the actual bytes
            // consumed, including the header of a portable snapshot if present.
            guard try bundleMetadata(source) == metadata, try regularFileSize(document.location) == inputSize,
                  document.isProject || inputSize == UInt64(document.sourceSize) else {
                throw PanError("The source changed during import. Try again.")
            }
            let data = ProvenanceFileDescriptor(
                path: document.location.path, checksumSHA256: document.projectHash ?? document.digest,
                fileSize: inputSize, role: .input
            )
            var inputs = [data] + metadata
            var members = ["dataset.pan", "manifest.json"]
            if case .cohort = document.content { members.append("loci.json") }
            if case .gbz = document.content { members.append("loci.json") }
            var outputs = try members.map { name in
                let file = stage.appendingPathComponent(name)
                return ProvenanceFileDescriptor(
                    path: destination.appendingPathComponent(name).path,
                    checksumSHA256: try ProvenanceFileHasher.sha256(of: file, cancellationCheck: { try Task.checkCancellation() }),
                    fileSize: try ProvenanceFileHasher.fileSize(of: file), role: .output
                )
            }
            // Only the catalog, manifests and databases actually copied into
            // this import belong here. Input and output bytes are identical.
            for member in annotations {
                try Task.checkCancellation()
                inputs.append(ProvenanceFileDescriptor(
                    path: source.appendingPathComponent(member.relativePath).path,
                    checksumSHA256: member.sha256, fileSize: member.size, role: .input))
                outputs.append(ProvenanceFileDescriptor(
                    path: destination.appendingPathComponent(member.relativePath).path,
                    checksumSHA256: member.sha256, fileSize: member.size, role: .output))
            }
            let explicit: [String: ParameterValue] = [
                "source": .file(source), "project": .file(project), "format": .string("json")
            ]
            var resolved = explicit
            resolved["destination"] = .file(destination)
            resolved["sourceSHA256"] = .string(document.digest)
            resolved["inputKind"] = .string(metadata.isEmpty ? (document.isProject ? "portable" : "standalone") : "bundle")
            let runtime = ProvenanceRuntimeIdentity()
            let version = WorkflowRun.currentAppVersion
            var builder = ProvenanceRunBuilder(workflowName: "Pangenome import", workflowVersion: "1",
                                               toolName: "lungfish-cli", toolVersion: version)
                .argv(argv).durableReplayArgv(argv)
                .options(explicit: explicit, defaults: [:], resolved: resolved).runtime(runtime)
            for input in inputs { builder = try builder.consumedInputSnapshot(input) }
            for output in outputs { builder = try builder.recordedOutputSnapshot(output) }
            let end = clock.now
            let step = ProvenanceStep(
                toolName: "lungfish-cli", toolVersion: version, argv: argv, durableReplayArgv: argv,
                resolvedOptions: resolved, runtimeIdentity: runtime, inputs: inputs, outputs: outputs,
                exitStatus: 0, wallTimeSeconds: end.timeIntervalSince(clock.startedAt),
                startedAt: clock.startedAt, completedAt: end
            )
            let envelope = try builder.step(step).complete(exitStatus: 0, startedAt: clock.startedAt, endedAt: end)
            try writer.write(envelope, to: stage, bundleLayoutRoot: destination)
        }
    }

    /// Obtain the outer file length without reopening a mutable input for reading.
    private static func regularFileSize(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let length = attributes[.size] as? NSNumber else {
            throw PanError("Choose a regular GFA, Rtab, or pangenome project file.")
        }
        return length.uint64Value
    }

    /// The session may be overridden by an app-owned sidecar. Include exactly
    /// the small files the bundle reader consults, excluding unrelated files.
    private static func bundleMetadata(_ source: URL) throws -> [ProvenanceFileDescriptor] {
        guard source.isFileURL, source.pathExtension.lowercased() == "lungfishpan",
              try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { return [] }
        let fd = try NoFollowFileSystem.openDirectoryHierarchy(source)
        defer { Darwin.close(fd) }
        var result: [ProvenanceFileDescriptor] = []
        for name in ["manifest.json", ".viewstate.json", "loci.json"] {
            let bytes: Data
            do {
                bytes = try NoFollowFileSystem.readRegularFile(named: name, inDirectory: fd, displayPath: source.path,
                                                           maximumSize: name == "loci.json" ? (96 << 20) : (1 << 20))
            } catch let error as POSIXError where name != "manifest.json" && error.code == .ENOENT {
                continue
            }
            result.append(ProvenanceFileDescriptor(
                path: source.appendingPathComponent(name).path,
                checksumSHA256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                fileSize: UInt64(bytes.count), role: .input
            ))
        }
        return result
    }
}
