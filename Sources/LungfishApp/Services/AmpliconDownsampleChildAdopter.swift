// AmpliconDownsampleChildAdopter.swift - Adopt the child bundle that lungfish-cli fastq amplicon-downsample wrote
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishIO
import LungfishWorkflow

/// Why the app refuses a Downsample per Amplicon child.
enum AmpliconDownsampleAdoptionError: Error, LocalizedError, Equatable {
    /// The run left its failure record and no manifest (plan Q-A5).
    case failedRun(URL)
    /// The folder holds no manifest of an amplicon downsample child.
    case notAnAmpliconChild(URL)

    var errorDescription: String? {
        switch self {
        case .failedRun(let url):
            return "Downsample per Amplicon did not finish. \(url.lastPathComponent) holds the run's failure record and no reads manifest."
        case .notAnAmpliconChild(let url):
            return "\(url.lastPathComponent) is not a Downsample per Amplicon result. It holds no manifest of one."
        }
    }
}

/// Adopts the child `lungfish-cli fastq amplicon-downsample` wrote (plan Q-A5). The command writes the child, its
/// manifest and its one provenance record, so the app keeps the manifest byte for byte, moves nothing and writes no
/// record of its own. The operation kind the app shows is `ampliconDownsample`.
struct AmpliconDownsampleChildAdopter: Sendable {
    /// The child, once its manifest names an amplicon downsample. A child holding a failure record and no manifest
    /// is refused, as is any other folder.
    func adopt(_ childURL: URL) throws -> URL {
        let child = childURL.standardizedFileURL
        guard let manifest = FASTQBundle.loadDerivedManifest(in: child) else {
            let record = child.appendingPathComponent(ProvenanceWriter.provenanceFilename)
            if FileManager.default.fileExists(atPath: record.path) {
                throw AmpliconDownsampleAdoptionError.failedRun(child)
            }
            throw AmpliconDownsampleAdoptionError.notAnAmpliconChild(child)
        }
        guard manifest.operation.kind == .ampliconDownsample else {
            throw AmpliconDownsampleAdoptionError.notAnAmpliconChild(child)
        }
        return child
    }

    /// Adopts each output of one run.
    func adopt(_ outputURLs: [URL]) throws -> [URL] {
        try outputURLs.map { try adopt($0) }
    }
}
