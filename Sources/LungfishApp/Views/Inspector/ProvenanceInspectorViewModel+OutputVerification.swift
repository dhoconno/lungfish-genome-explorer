// ProvenanceInspectorViewModel+OutputVerification.swift - Tie a selected output to the bytes on disk
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

extension ProvenanceInspectorViewModel {
    nonisolated static let maximumVerificationFileSize: UInt64 = 256 * 1024 * 1024

    struct SelectedOutputProof: Sendable {
        let file: ProvenanceFileStamp
        let record: ProvenanceFileStamp

        func stillMatches(_ url: URL, record recordURL: URL) -> Bool {
            ProvenanceFileStamp(url: url) == file && ProvenanceFileStamp(url: recordURL) == record
        }
    }

    enum OutputCheckFailure: Error {
        case changed
        case tooLarge
    }

    /// Nil means the selection is history, a directory, or a member of a result without its own output claim.
    /// An adjacent file record always makes a claim, even if its original path moved or its digest is missing.
    nonisolated static func verifySelectedOutput(
        at url: URL, record: URL, reading: ProvenanceEnvelopeReader.Reading
    ) throws -> SelectedOutputProof? {
        try Task.checkCancellation()
        let selected = url.standardizedFileURL.path
        let recordPath = record.standardizedFileURL.path
        guard selected != recordPath else { return nil }
        var directory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
        if exists && directory.boolValue { return nil }

        let adjacent = ProvenanceRecorder.fileSidecarURL(for: url).standardizedFileURL.path == recordPath
        let payload = ProvenanceFileStamp(url: url)
        let envelope = reading.envelope
        // Folder records can also describe an entire directory. Only the selected file itself counts here.
        if !adjacent {
            // Preserve dedicated track and typed-record loaders. Their records can describe a source
            // or a containing bundle instead of claiming to be this file’s own record.
            guard reading.shape == .envelope || record.lastPathComponent == ProvenanceRecorder.provenanceFilename else {
                return nil
            }
            let folder = record.deletingLastPathComponent()
            // Explicit step and envelope outputs can be reports or indexes. A loose files entry
            // is eligible only with output role, just as in ProvenanceLineageResolver.allOutputs.
            let outputs = envelope.outputs + (envelope.output.map { [$0] } ?? [])
                + envelope.steps.flatMap(\.outputs) + envelope.files.filter { $0.role == .output }
            let named = outputs.contains { descriptor in
                let path = URL(fileURLWithPath: descriptor.path, isDirectory: false, relativeTo: folder)
                    .standardizedFileURL.path
                return path == selected || path == payload?.resolvedPath
            }
            guard named else { return nil }
        }
        guard let payload, let recordStamp = ProvenanceFileStamp(url: record) else {
            throw OutputCheckFailure.changed
        }
        guard payload.size <= maximumVerificationFileSize else { throw OutputCheckFailure.tooLarge }

        // The finder decoded before the record stamp. Confirm the same envelope under that stamp.
        // A typed record is converted by its own reader and cannot be decoded here as an envelope.
        if reading.shape == .envelope {
            guard try ProvenanceEnvelopeReader.read(fromSidecar: record) == reading else {
                throw OutputCheckFailure.changed
            }
        }
        let checked = try envelope.validateOutputFile(at: url, recordURL: record) {
            try Task.checkCancellation()
            // Stop if a writer replaces or extends the file while the streaming check is running.
            guard ProvenanceFileStamp(url: url) == payload else { throw OutputCheckFailure.changed }
        }
        try Task.checkCancellation()
        guard checked == payload else { throw OutputCheckFailure.changed }
        return SelectedOutputProof(file: checked, record: recordStamp)
    }

    /// Never hand the missing-state presentation a command, raw record, lineage or exportable envelope.
    nonisolated static func withheldOutput(_ original: ProvenanceAuditResult, reason: Error) -> LookupOutcome {
        var audit = original
        audit.checkedSelectedOutput = true
        audit.status = .unverified
        let message: String
        switch reason {
        case GUIImportedProvenanceRehydratorError.sourceOutputIntegrityMismatch(_):
            audit.status = .stale
            message = "This file does not match its record. Check both against the originals before using this result."
        case GUIImportedProvenanceRehydratorError.sourceOutputIntegrityMissing(_):
            message = "The record lacks a usable checksum and size for this file. Check the original output and record."
        case OutputCheckFailure.tooLarge:
            message = "This file exceeds the Inspector’s 256 MiB limit. Verify the file against its record before use."
        case OutputCheckFailure.changed:
            message = "The file or its record changed or became unavailable. Check both and select the file again."
        default:
            message = "The Inspector could not check this file against its record. Check that both files are readable."
        }
        audit.messages.insert(message, at: 0)
        return LookupOutcome(audit: audit, resolvedEnvelope: nil, resolvedSidecarURL: nil, upstreamRuns: [])
    }
}
