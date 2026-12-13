// FASTQOperationOutputImporter+Identity.swift - The identity importer and the app's FASTQ ingestor
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishOperations
import LungfishWorkflow

struct IdentityFASTQOperationImporter: FASTQOperationDirectImporting {
    func importOutputs(
        at outputURLs: [URL],
        forResolvedRequest request: FASTQOperationLaunchRequest,
        originalRequest: FASTQOperationLaunchRequest,
        outputDirectory: URL,
        progress: FASTQOperationImportProgressHandler?
    ) async throws -> [URL] {
        _ = request
        _ = originalRequest
        _ = outputDirectory
        _ = progress
        return outputURLs
    }
}

struct AppFASTQOutputIngestor: FASTQOutputIngesting {
    func ingest(
        config: FASTQIngestionConfig,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> FASTQIngestionResult {
        try await FASTQIngestionPipeline().run(config: config, progress: progress)
    }
}
