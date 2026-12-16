// FASTQImportConfigSheet+DownloadSummary.swift - The import sheet's summary of runs not downloaded yet
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO

extension FASTQImportConfigSheet {

    /// Summary for runs that are about to be downloaded, whose files do not exist
    /// locally yet. `knownDownloadBytes` is the size the archive reports, when known.
    nonisolated static func downloadSummary(pairs: [FASTQFilePair], knownDownloadBytes: Int64?) -> String {
        let sizeLine = "Download size: " + (knownDownloadBytes.map { LungfishFormatters.formatBytes($0) } ?? "shown when the download starts")
        if pairs.count == 1 {
            let pair = pairs[0]
            if pair.r2 != nil {
                return "\(pair.summaryFileLines)\n\(sizeLine)"
            }
            return "\(pair.r1.lastPathComponent)\n\(sizeLine)"
        }
        let pairedCount = pairs.filter(\.isPaired).count
        let singleCount = pairs.count - pairedCount
        var lines = ["\(pairs.count) runs selected"]
        if pairedCount > 0 { lines.append("  \(pairedCount) paired-end") }
        if singleCount > 0 { lines.append("  \(singleCount) single-end") }
        lines.append(sizeLine)
        return lines.joined(separator: "\n")
    }
}
