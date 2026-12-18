// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

public enum CondaOfflinePackError: Error, LocalizedError, Sendable {
    case invalidPack(String)
    case archiveFailed(operation: String, stderr: String)
    case runtimeProbeFailed(ManagedToolSourceRuntimeProbe)
    case failureProvenanceWriteFailed(originalFailure: String, provenanceFailure: String)

    public var errorDescription: String? {
        switch self {
        case .invalidPack(let message):
            return message
        case .archiveFailed(let operation, let stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if detail.isEmpty {
                return "Failed to \(operation) offline conda pack archive"
            }
            return "Failed to \(operation) offline conda pack archive: \(detail)"
        case .runtimeProbeFailed(let probe):
            return "Managed Bracken runtime probe failed after offline import: \(URL(fileURLWithPath: probe.executablePath).lastPathComponent) exited \(probe.exitStatus)."
        case .failureProvenanceWriteFailed(let originalFailure, let provenanceFailure):
            return "Offline conda pack failed (\(originalFailure)), and required failure provenance could not be written: \(provenanceFailure)"
        }
    }
}
