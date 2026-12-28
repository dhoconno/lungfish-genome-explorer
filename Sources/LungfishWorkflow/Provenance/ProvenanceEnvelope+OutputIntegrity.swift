// ProvenanceEnvelope+OutputIntegrity.swift - Check one selected output before using its record
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore

extension ProvenanceEnvelope {
    /// A lookup finds a candidate, even after another file replaced the output. Check the
    /// selected bytes only at a boundary that needs that claim. Never modify the record.
    /// The caller can compare the returned stamp again just before publication.
    @discardableResult
    package func validateOutputFile(
        at fileURL: URL, recordURL: URL, cancellationCheck: () throws -> Void = {}
    ) throws -> ProvenanceFileStamp {
        try cancellationCheck()
        typealias Failure = GUIImportedProvenanceRehydratorError
        guard let before = ProvenanceFileStamp(url: fileURL),
              try fileURL.canonicalFileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Failure.sourceOutputMissing(fileURL.path)
        }

        // Include step-only outputs and index files. Never use an input, the origin path
        // or a different output's matching digest to excuse a mismatch at this path.
        let outputs = ProvenanceLineageResolver.allOutputs(of: self)
        let directory = recordURL.deletingLastPathComponent()
        let selected = fileURL.standardizedFileURL.path
        var matches = outputs.filter { descriptor in
            let path = URL(fileURLWithPath: descriptor.path, isDirectory: false, relativeTo: directory)
                .standardizedFileURL.path
            return path == selected || path == before.resolvedPath
        }
        // A loose output and its own sidecar may have moved together. Only a single
        // output path can be rebound this way, and it still has to pass the byte check.
        if matches.isEmpty,
           recordURL.standardizedFileURL.path == ProvenanceRecorder.fileSidecarURL(for: fileURL).standardizedFileURL.path,
           Set(outputs.map(\.path)).count == 1,
           let path = outputs.first?.path, !path.isEmpty, path != "-",
           !path.hasPrefix("pipe:"), !path.contains("://") {
            matches = outputs
        }

        // Use the same recorded-removal rule as a relocated copy. A partial duplicate
        // cannot supply the missing half of another descriptor or contradict a full one.
        let claims = matches.compactMap { GUIImportedProvenanceRehydrator.presentBytes(of: $0, in: self) }
        guard let complete = claims.first(where: { $0.checksumSHA256 != nil && $0.fileSize != nil }),
              let checksum = complete.checksumSHA256?.lowercased(), let size = complete.fileSize else {
            throw Failure.sourceOutputIntegrityMissing(fileURL.path)
        }
        guard size == before.size, claims.allSatisfy({
            ($0.fileSize ?? size) == size && ($0.checksumSHA256?.lowercased() ?? checksum) == checksum
        }) else {
            throw Failure.sourceOutputIntegrityMismatch(fileURL.path)
        }

        // This comparison value carries the recorded size and digest, never a digest
        // generated from today's bytes. The shared verifier streams the selected file once.
        let expected = ProvenanceFileDescriptor(path: complete.path, checksumSHA256: checksum, fileSize: size, role: .output)
        try GUIImportedProvenanceRehydrator.validateFileOutputIntegrity(
            [expected], sourceURL: fileURL, cancellationCheck: cancellationCheck
        )
        guard ProvenanceFileStamp(url: fileURL) == before else {
            throw Failure.sourceOutputIntegrityMismatch(fileURL.path)
        }
        return before
    }
}
