// FASTQIndependentCopyService.swift - Save Independent Copy and Materialize in Place for derived FASTQ bundles
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishWorkflow

/// Why a copy or an in-place materialization did not happen. Each description is the sentence the app shows.
package enum FASTQIndependentCopyError: LocalizedError, Equatable {
    case notImplemented

    package var errorDescription: String? {
        switch self {
        case .notImplemented: return "Not implemented."
        }
    }
}

/// Makes a derived FASTQ bundle independent of its source (bundle panel L9).
package struct FASTQIndependentCopyService: Sendable {
    package init(runner: NativeToolRunner = .shared) {}

    /// Writes a full bundle at `destination`, outside `source`, that reads with the source gone.
    @discardableResult
    package func saveIndependentCopy(
        of source: URL, to destination: URL, progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> URL {
        throw FASTQIndependentCopyError.notImplemented
    }

    /// Gives a virtual bundle its own full reads, in the bundle it already is.
    @discardableResult
    package func materializeInPlace(_ bundle: URL, progress: (@Sendable (String) -> Void)? = nil) async throws -> URL {
        throw FASTQIndependentCopyError.notImplemented
    }
}
