// FASTQDerivativeOperation+AmpliconDownsample.swift - The settings a per-amplicon downsampled child records
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The settings and counts of one `fastq amplicon-downsample` run, stored in the child's manifest beside the operation.
///
/// The seed goes in ``FASTQDerivativeOperation/randomSeed``. Every other setting, the tool versions and the checksums go
/// in the provenance record the run writes, so this keeps what the sidebar, the Inspector and the viewer show.
public struct FASTQAmpliconDownsampleParameters: Codable, Sendable, Equatable {

    /// What one counted unit is.
    public enum Unit: String, Codable, Sendable {
        /// A single read (ONT or single-end Illumina).
        case read
        /// A read pair, counted once.
        case pair
    }

    /// The most units each amplicon group keeps.
    public var cap: Int
    /// Whether a unit is a read or a pair.
    public var unit: Unit
    /// `illumina` or `ont`, as the run used it.
    public var platform: String
    /// `de-novo` or `primer-bed`.
    public var route: String
    /// `quality` or `none`.
    public var floor: String
    /// The mean Phred below which an over-cap group drops a unit first, nil when the floor is off.
    public var minMeanQuality: Double?
    /// The name of the seeded key that orders the units, `amplicon-unit-key-v1`.
    public var keyName: String
    /// Units read from the parent.
    public var inputUnits: Int
    /// Units the child keeps.
    public var keptUnits: Int
    /// Amplicon groups formed, not counting the unassigned group.
    public var amplicons: Int
    /// Amplicon groups that held no more than the cap and kept every unit.
    public var ampliconsUnderCap: Int

    public init(
        cap: Int,
        unit: Unit,
        platform: String,
        route: String,
        floor: String,
        minMeanQuality: Double?,
        keyName: String,
        inputUnits: Int,
        keptUnits: Int,
        amplicons: Int,
        ampliconsUnderCap: Int
    ) {
        self.cap = cap
        self.unit = unit
        self.platform = platform
        self.route = route
        self.floor = floor
        self.minMeanQuality = minMeanQuality
        self.keyName = keyName
        self.inputUnits = inputUnits
        self.keptUnits = keptUnits
        self.amplicons = amplicons
        self.ampliconsUnderCap = ampliconsUnderCap
    }

    /// The cap with thousands grouped by commas, as the sidebar shows it ("1,000").
    public var groupedCap: String {
        Self.grouped(cap)
    }

    /// "reads" or "read pairs".
    public var unitNounPlural: String {
        unit == .pair ? "read pairs" : "reads"
    }

    /// The sidebar label, "Up to 1,000 reads per amplicon" or "Up to 1,000 read pairs per amplicon".
    public var sidebarLabel: String {
        "Up to \(groupedCap) \(unitNounPlural) per amplicon"
    }

    /// An integer with thousands grouped by commas, independent of the locale.
    public static func grouped(_ value: Int) -> String {
        let digits = String(value.magnitude)
        var out = ""
        for (index, character) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { out.append(",") }
            out.append(character)
        }
        return value < 0 ? "-" + out : out
    }
}

extension FASTQDerivativeOperation {

    /// The operation a per-amplicon downsampled child records, its seed in ``randomSeed``. `toolUsed` names the tool
    /// that placed the units in amplicons: vsearch for de novo bins, minimap2 for a primer BED (review L2, B1).
    public static func ampliconDownsample(
        _ parameters: FASTQAmpliconDownsampleParameters,
        seed: UInt64,
        toolUsed: String = "vsearch",
        toolVersion: String?,
        toolCommand: String?,
        createdAt: Date = Date()
    ) -> FASTQDerivativeOperation {
        var operation = FASTQDerivativeOperation(
            kind: .ampliconDownsample,
            createdAt: createdAt,
            count: parameters.cap,
            toolUsed: toolUsed,
            toolVersion: toolVersion,
            toolCommand: toolCommand,
            randomSeed: seed
        )
        operation.ampliconDownsample = parameters
        return operation
    }

    /// The folder label of the kind, `amplicon-cap-n1000`.
    var ampliconDownsampleShortLabel: String {
        "amplicon-cap-n\(ampliconDownsample?.cap ?? count ?? 1000)"
    }

    /// The sidebar text of the kind.
    var ampliconDownsampleSummary: String {
        if let parameters = ampliconDownsample { return parameters.sidebarLabel }
        return "Up to \(FASTQAmpliconDownsampleParameters.grouped(count ?? 1000)) reads per amplicon"
    }

    /// The methods sentence of the kind.
    func ampliconDownsampleMethodsSentence(tool: String) -> String {
        let cap = FASTQAmpliconDownsampleParameters.grouped(ampliconDownsample?.cap ?? count ?? 1000)
        let noun = ampliconDownsample?.unitNounPlural ?? "reads"
        let seed = randomSeed.map(String.init) ?? "1"
        let route = ampliconDownsample?.route == "primer-bed"
            ? "amplicons named by a primer BED file"
            : "amplicon groups formed by clustering the reads"
        return "Reads were downsampled per amplicon\(tool), keeping up to \(cap) \(noun) in each of the \(route) "
            + "(seed \(seed))."
    }
}
