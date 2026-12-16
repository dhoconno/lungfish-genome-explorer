// FASTQIngestionPipeline+Originals.swift - The pipeline removes its inputs, and a removal that fails stops the run
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import os.log
import LungfishCore

private let originalsLogger = Logger(subsystem: LogSubsystem.workflow, category: "FASTQIngestionPipeline")

extension FASTQIngestionPipeline {

    /// Removes each input other than `output` once the stored file exists and every check passed.
    ///
    /// Fix round 2 of lane F-TGCLUMP (Codex recheck S1). A removal that failed was once ignored, so an ONT bundle
    /// kept the payload a storage tool read beside the file it stored, and every later tool read both. A removal
    /// that fails now stops the run with words that name the file, and the file is kept.
    static func removeOriginals(_ inputs: [URL], keeping output: URL) throws {
        for original in inputs where original.standardizedFileURL != output.standardizedFileURL {
            do {
                try FileManager.default.removeItem(at: original)
            } catch {
                throw FASTQIngestionError.originalNotRemoved(original.lastPathComponent, error.localizedDescription)
            }
            originalsLogger.info("Deleted original: \(original.lastPathComponent)")
        }
    }
}
