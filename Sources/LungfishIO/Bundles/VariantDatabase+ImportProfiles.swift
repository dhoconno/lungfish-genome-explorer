// VariantDatabase+ImportProfiles.swift - The profile a VCF import runs under, its SQLite settings and its index list
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT
//
// Moved out of VariantDatabase+CreateFromVCF.swift with no change to a line (lane VARS3), so that file falls back
// under its row in scripts/ratchets/file-size.baseline.

import Foundation

extension VariantDatabase {

    static func resolveImportProfile(_ requested: VCFImportProfile, inputFileSize: Int64) -> VCFImportProfile {
        guard requested == .auto else { return requested }
        let physicalRAMGiB = Double(ProcessInfo.processInfo.physicalMemory) / Double(1 << 30)
        let inputGiB = Double(max(0, inputFileSize)) / Double(1 << 30)
        // Very large files or large-ish files on limited RAM: ultra-low-memory with
        // upfront indexes to avoid multi-GB sorts during post-insert index creation.
        if inputGiB >= 5.0 || (inputGiB >= 2.0 && physicalRAMGiB <= 16) {
            return .ultraLowMemory
        }
        if physicalRAMGiB <= 12 || inputGiB >= 1.5 {
            return .lowMemory
        }
        return .fast
    }

    /// All index statements used by `createFromVCF`, ordered from cheapest to most
    /// expensive.  The ordering ensures that if index creation is interrupted, the
    /// most important indexes (variants region) will already exist.
    static let allIndexStatements: [(name: String, sql: String)] = [
        ("idx_variants_region", "CREATE INDEX IF NOT EXISTS idx_variants_region ON variants(chromosome, position, end_pos)"),
        ("idx_variants_type", "CREATE INDEX IF NOT EXISTS idx_variants_type ON variants(variant_type)"),
        ("idx_variants_id", "CREATE INDEX IF NOT EXISTS idx_variants_id ON variants(variant_id COLLATE NOCASE)"),
        ("idx_samples_name", "CREATE INDEX IF NOT EXISTS idx_samples_name ON samples(name)"),
        ("idx_genotypes_variant", "CREATE INDEX IF NOT EXISTS idx_genotypes_variant ON genotypes(variant_id)"),
        ("idx_genotypes_sample", "CREATE INDEX IF NOT EXISTS idx_genotypes_sample ON genotypes(sample_name)"),
        ("idx_variant_info_key", "CREATE INDEX IF NOT EXISTS idx_variant_info_key ON variant_info(key)"),
        ("idx_variant_info_key_value", "CREATE INDEX IF NOT EXISTS idx_variant_info_key_value ON variant_info(key, value)"),
    ]

    static func importTuning(for profile: VCFImportProfile) -> ImportTuning {
        switch profile {
        case .lowMemory:
            return ImportTuning(
                workerThreads: 1,
                cacheKB: 4 * 1024,
                pageSizeKB: 4,
                writeBudget: 8_000,
                minWriteBudget: 2_000,
                shrinkEveryCommits: 1,
                shrinkEveryCommit: true,
                memoryProbeVariantInterval: 5_000,
                memoryPressureThresholdFraction: 0.62,
                memoryPressureRelaxFraction: 0.42,
                createIndexesUpFront: false,
                maxVariantInfoKeysPerVariant: 0,
                skipVariantInfo: false,
                connectionResetInterval: 0
            )
        case .fast:
            return ImportTuning(
                workerThreads: max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 1)),
                cacheKB: 32 * 1024,
                pageSizeKB: 4,
                writeBudget: 80_000,
                minWriteBudget: 8_000,
                shrinkEveryCommits: 6,
                shrinkEveryCommit: false,
                memoryProbeVariantInterval: 10_000,
                memoryPressureThresholdFraction: 0.70,
                memoryPressureRelaxFraction: 0.50,
                createIndexesUpFront: false,
                maxVariantInfoKeysPerVariant: 0,
                skipVariantInfo: false,
                connectionResetInterval: 0
            )
        case .ultraLowMemory:
            // Designed for multi-GB VCFs that produce 50GB+ databases.
            // Key differences from other profiles:
            //  - NO indexes during insert (deferred to a separate phase/process)
            //  - NO variant_info EAV table (raw INFO stored in variants.info)
            //  - synchronous = NORMAL to prevent dirty page accumulation in macOS UBC
            //  - Periodic connection reset to fight malloc fragmentation
            //  - 32KB page size to reduce B-tree depth
            //  - Large write budget (no index overhead = fast commits)
            return ImportTuning(
                workerThreads: 1,
                cacheKB: 4 * 1024,
                pageSizeKB: 32,
                writeBudget: 12_000,
                minWriteBudget: 1_500,
                shrinkEveryCommits: 1,
                shrinkEveryCommit: true,
                memoryProbeVariantInterval: 2_000,
                memoryPressureThresholdFraction: 0.55,
                memoryPressureRelaxFraction: 0.38,
                createIndexesUpFront: false,
                maxVariantInfoKeysPerVariant: 0,
                skipVariantInfo: true,
                connectionResetInterval: 2_000_000
            )
        case .auto:
            // Auto is resolved before this method is called.
            return importTuning(for: .lowMemory)
        }
    }

}
