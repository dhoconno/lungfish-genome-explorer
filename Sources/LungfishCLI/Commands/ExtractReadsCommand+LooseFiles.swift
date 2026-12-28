// ExtractReadsCommand+LooseFiles.swift - Publish a group of by-ID FASTQs without replacing earlier work
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Darwin
import Foundation
import LungfishWorkflow

struct LooseReadIDPublication: Sendable {
    let directory: URL
    let destinations: [URL]
    let stagingDirectory: URL

    static func prepare(for command: ExtractReadsSubcommand, directory: URL, base: String) throws -> Self? {
        guard command.byId, command.bamFile == nil, !command.createBundle, command.bundleName == nil else {
            return nil
        }
        return try Self(directory: directory, base: base, sourceCount: command.sourceFiles.count)
    }

    init(directory: URL, base: String, sourceCount: Int) throws {
        guard sourceCount > 0 else { throw ExtractReadsRefusal("Supply at least one FASTQ with --source.") }
        self.directory = directory
        // Mirror ReadExtractionService.extractByReadIDs. Check its actual return paths too.
        let stem = ExtractionBundleNaming.sanitizeFilename(base)
        destinations = (0..<sourceCount).map { index in
            let suffix = sourceCount == 1 ? "" : "_R\(index + 1)"
            return directory.appendingPathComponent("\(stem)\(suffix).fastq.gz")
        }
        stagingDirectory = directory.appendingPathComponent(".extract-reads-\(UUID().uuidString)", isDirectory: true)
        try requireVacant()
        try FileManager.default.createDirectory(
            at: stagingDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
    }

    func discard() { try? FileManager.default.removeItem(at: stagingDirectory) }

    private var staged: [URL] { destinations.map { stagingDirectory.appendingPathComponent($0.lastPathComponent) } }
    private var protected: [URL] {
        destinations.flatMap { [$0] + ProvenancePublicationArtifacts.fileSidecarArtifacts(for: $0) }
    }

    private func requireVacant() throws {
        for url in protected {
            var info = stat()
            guard url.path.withCString({ Darwin.lstat($0, &info) != 0 && errno == ENOENT }) else {
                throw ExtractReadsRefusal("Cannot reserve \(url.lastPathComponent). Choose a new output name or an empty folder.")
            }
        }
    }

    func finalResult(_ result: ReadExtractionResult) throws -> ReadExtractionResult {
        guard result.fastqURLs == staged else {
            throw ExtractReadsRefusal("The extraction produced unexpected file names. No files were published.")
        }
        return ReadExtractionResult(
            fastqURLs: destinations, readCount: result.readCount,
            pairedEnd: result.pairedEnd, pairingMode: result.pairingMode
        )
    }

    // Hash only the bytes the tool wrote. The run, its step and each focused record name the final files.
    func records() throws -> [FileRecord] {
        try zip(staged, destinations).map { temporary, destination in
            let values = try temporary.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw CocoaError(.fileReadUnknown)
            }
            let record = ProvenanceRecorder.fileRecord(url: temporary, role: .output)
            return FileRecord(
                path: destination.standardizedFileURL.path, sha256: record.sha256,
                sizeBytes: record.sizeBytes, format: record.format, role: record.role
            )
        }
    }

    func publish(_ envelope: ProvenanceEnvelope, writer: ProvenanceWriter, finish: () throws -> Void) throws {
        guard envelope.outputs.map(\.path) == destinations.map({ $0.standardizedFileURL.path }) else {
            throw ExtractReadsRefusal("The record does not describe the extracted files.")
        }
        try requireVacant()
        for (temporary, descriptor) in zip(staged, envelope.outputs) {
            try Task.checkCancellation()
            try writer.write(
                envelope.focusedOnOutput(descriptor), toSidecar: ProvenanceRecorder.fileSidecarURL(for: temporary)
            )
        }

        // Freeze the writer's companion names before the first move. A missing staged file must fail publication.
        let prepared = Set(try FileManager.default.contentsOfDirectory(atPath: stagingDirectory.path))
        // A different run may have arrived during extraction or signing. Never adopt its artifacts.
        try requireVacant()
        let transaction = try ScientificFilePublicationTransaction(protectedURLs: protected, fileDestinations: protected)
        do { try requireVacant() } catch {
            transaction.commit() // No mutations yet. Discard the snapshot without restoring a foreign file.
            throw error
        }
        do {
            for (temporary, destination) in zip(staged, destinations) {
                try Task.checkCancellation()
                try transaction.publish(stagedURL: temporary, to: destination, replacingExisting: false)
                let sidecar = ProvenanceRecorder.fileSidecarURL(for: destination)
                for companion in ProvenancePublicationArtifacts.sidecarArtifacts(for: sidecar).dropFirst() {
                    let source = stagingDirectory.appendingPathComponent(companion.lastPathComponent)
                    if prepared.contains(companion.lastPathComponent) {
                        try transaction.publish(stagedURL: source, to: companion, replacingExisting: false)
                    }
                }
                try transaction.publish(
                    stagedURL: ProvenanceRecorder.fileSidecarURL(for: temporary), to: sidecar, replacingExisting: false
                )
            }
            try transaction.validateCurrentOwnership()
            try Task.checkCancellation()
            try finish() // Publish the shared folder record last, while rollback is still possible.
            transaction.commit()
        } catch {
            try transaction.rollback(after: error)
        }
    }
}
