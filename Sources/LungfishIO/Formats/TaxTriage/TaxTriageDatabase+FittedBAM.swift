// TaxTriageDatabase+FittedBAM.swift - The samples whose recorded BAM build-db took by a fit of its name
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

extension TaxTriageDatabase {
    /// Metadata key holding, as a JSON array of sample ids, each sample whose recorded BAM `build-db taxtriage` took
    /// from a scan of `minimap2/` because neither name the pipeline gives a sample's BAM was there (Phase 4 close, row
    /// BUILDDB-BAM-FIT). Every build since then writes it, `[]` when it fitted none. A database of an older build has
    /// no key, so nothing marks a BAM it fitted. Extract Reads refuses a sample of it whose recorded BAM has any name
    /// but the sample's own two, and reads the other samples as they are, until the database is built again (S1/S2
    /// sweep, lane BUILDDB-OLDER-DB-CLI).
    public static let fittedBAMSamplesMetadataKey = "fitted_bam_samples"

    /// The metadata value for `samples`, a JSON array of the distinct ids in byte order.
    public static func fittedBAMSamplesMetadataValue(_ samples: [String]) -> String {
        let sorted = Set(samples).sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        guard let data = try? JSONEncoder().encode(sorted), let value = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return value
    }

    /// The samples that `metadata` marks as fitted, empty for a database with no mark.
    public static func fittedBAMSamples(in metadata: [String: String]) -> Set<String> {
        guard let value = metadata[fittedBAMSamplesMetadataKey],
              let samples = try? JSONDecoder().decode([String].self, from: Data(value.utf8)) else { return [] }
        return Set(samples)
    }

    /// The metadata of the database at `url`, read through a read-only open, empty for a missing or unreadable database.
    /// It reads the file, so the Inspector calls it from its detached lookup (AFFECTED-REPAIRED-RESULT-KEEPS-NOTICE).
    public static func metadata(ofDatabaseAt url: URL) -> [String: String] {
        guard FileManager.default.fileExists(atPath: url.path), let database = try? TaxTriageDatabase(at: url) else { return [:] }
        return (try? database.fetchMetadata()) ?? [:]
    }

    /// True for a database of a build before BUILDDB-BAM-FIT (no `fitted_bam_samples` key) with a row whose BAM is
    /// neither `{sample}.bam` nor `{sample}.{sample}.dwnld.references.bam`, the only databases that can hold another
    /// sample's BAM. ``isStale(forResultDirectory:)`` reads it (MGR-1, the narrowed rule of the BIO review of BUILDDB-FIX).
    func recordsUnmarkedFittedBAM(_ metadata: [String: String]) -> Bool {
        guard metadata[Self.fittedBAMSamplesMetadataKey] == nil,
              let samples = try? fetchSamples().map(\.sample),
              let rows = try? fetchRows(samples: samples) else { return false }
        return rows.contains { row in
            guard let path = row.bamPath else { return false }
            let name = URL(fileURLWithPath: path).lastPathComponent
            return name != "\(row.sample).bam" && name != "\(row.sample).\(row.sample).dwnld.references.bam"
        }
    }
}
