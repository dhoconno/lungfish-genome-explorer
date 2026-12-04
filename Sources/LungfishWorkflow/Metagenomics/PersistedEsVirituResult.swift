// PersistedEsVirituResult.swift - The JSON form of an EsViritu result sidecar
// Copyright (c) 2025 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

// MARK: - PersistedEsVirituResult

/// Codable representation of an EsViritu result for JSON serialization.
///
/// File paths are stored as relative filenames (not absolute paths) so the
/// sidecar remains valid if the output directory is moved.
struct PersistedEsVirituResult: Codable, Sendable {
    let config: EsVirituConfig
    let detectionPath: String
    let assemblyPath: String?
    let taxProfilePath: String?
    let coveragePath: String?
    let virusCount: Int
    let runtime: TimeInterval
    let toolVersion: String
    let provenanceId: UUID?
    let savedAt: Date
}

// MARK: - EsVirituResultLoadError

/// Errors that can occur when loading a persisted EsViritu result.
public enum EsVirituResultLoadError: Error, LocalizedError, Sendable {

    /// The `esviritu-result.json` sidecar was not found.
    case sidecarNotFound(URL)

    public var errorDescription: String? {
        switch self {
        case .sidecarNotFound(let url):
            return "No saved EsViritu result in \(url.path)"
        }
    }
}
