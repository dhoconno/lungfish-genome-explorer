// AmpliconRouteComparison.swift - bed-vs-denovo.tsv: the de novo bins and kept sets measured against the primer BED
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The `--compare-de-novo` table (plan Primer BED mode, X2). Units count by the BED amplicon the fragment-end rule gave
/// them, and units the BED leaves in `unassigned` count in no amplicon.
///
/// - Purity: over de novo groups (not `unassigned`), the share of their BED-placed units in each group's majority
///   amplicon.
/// - Completeness: over BED amplicons of 5 or more units, the share of their units in each amplicon's main de novo
///   group, `unassigned` never a main group (as AmpliconBinningConformanceTests counts it).
/// - Kept counts come from the same selection on each route's groups, with the run's cap, seed and floor.
public struct AmpliconRouteComparison: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let amplicon: String
        public let bedUnits: Int
        /// The de novo group holding most of the amplicon's units, nil when all are in `unassigned`.
        public let mainGroup: String?
        public let mainShare: Double
        public let deNovoGroups: Int
        public let keptBED: Int
        public let keptDeNovo: Int
    }

    public let rows: [Row]
    public let purity: Double
    public let completeness: Double
    /// De novo groups that are the main group of two or more amplicons.
    public let sharedMainGroups: Int
    /// Amplicons with units that the de novo route keeps none of.
    public let ampliconsAtZero: [String]
    /// Amplicons whose de novo kept count is under 90% of min(cap, BED units).
    public let ampliconsUnder90: [String]
    /// Amplicons whose de novo kept count is over 110% of the cap.
    public let ampliconsOver110: [String]

    init(bed: AmpliconBinningState, bedAmplicons: [Int32], deNovo: AmpliconBinningState, scheme: AmpliconPrimerScheme,
         options: AmpliconDownsampleOptions) {
        let keptBED = Self.kept(bed, options: options)
        let deNovoGroups = AmpliconGroupCompaction(state: deNovo)
        let keptDeNovo = Self.kept(deNovo, options: options)
        self.init(bedAmplicons: bedAmplicons, deNovoGroupOfUnit: deNovoGroups.groupOfUnit, deNovoNames: deNovoGroups.names,
                  keptBED: keptBED, keptDeNovo: keptDeNovo, scheme: scheme, cap: options.cap)
    }

    /// The table from each unit's BED amplicon (-1 for none), de novo group (-1 for `unassigned`) and kept flags.
    public init(bedAmplicons: [Int32], deNovoGroupOfUnit: [Int32], deNovoNames: [String], keptBED: [Bool],
                keptDeNovo: [Bool], scheme: AmpliconPrimerScheme, cap: Int) {
        let count = scheme.amplicons.count
        var units = [Int](repeating: 0, count: count)
        var byGroup = [[Int32: Int]](repeating: [:], count: count)
        var keptB = [Int](repeating: 0, count: count)
        var keptD = [Int](repeating: 0, count: count)
        var majority: [Int32: [Int32: Int]] = [:]
        for unit in bedAmplicons.indices {
            let amplicon = bedAmplicons[unit]
            guard amplicon >= 0 else { continue }
            let index = Int(amplicon)
            let group = deNovoGroupOfUnit[unit]
            units[index] += 1
            if keptBED[unit] { keptB[index] += 1 }
            if keptDeNovo[unit] { keptD[index] += 1 }
            if group >= 0 {
                byGroup[index][group, default: 0] += 1
                majority[group, default: [:]][amplicon, default: 0] += 1
            }
        }
        var rows: [Row] = []
        var mainOf: [Int32: Int] = [:]
        var mainUnits = 0
        var countedUnits = 0
        for index in 0..<count {
            let main = byGroup[index].max { ($0.value, $1.key) < ($1.value, $0.key) }
            if let main { mainOf[main.key, default: 0] += 1 }
            if units[index] >= 5 {
                countedUnits += units[index]
                mainUnits += main?.value ?? 0
            }
            rows.append(Row(
                amplicon: scheme.amplicons[index].name, bedUnits: units[index],
                mainGroup: main.map { deNovoNames[Int($0.key)] },
                mainShare: units[index] == 0 ? 0 : Double(main?.value ?? 0) / Double(units[index]),
                deNovoGroups: byGroup[index].count, keptBED: keptB[index], keptDeNovo: keptD[index]
            ))
        }
        let groupSizes = majority.values.reduce(0) { $0 + $1.values.reduce(0, +) }
        let majorityUnits = majority.values.reduce(0) { $0 + ($1.values.max() ?? 0) }
        self.rows = rows
        self.purity = groupSizes == 0 ? 0 : Double(majorityUnits) / Double(groupSizes)
        self.completeness = countedUnits == 0 ? 0 : Double(mainUnits) / Double(countedUnits)
        self.sharedMainGroups = mainOf.values.filter { $0 >= 2 }.count
        self.ampliconsAtZero = rows.filter { $0.bedUnits > 0 && $0.keptDeNovo == 0 }.map(\.amplicon)
        self.ampliconsUnder90 = rows.filter {
            $0.bedUnits > 0 && Double($0.keptDeNovo) < 0.9 * Double(min(cap, $0.bedUnits))
        }.map(\.amplicon)
        self.ampliconsOver110 = rows.filter { Double($0.keptDeNovo) > 1.1 * Double(cap) }.map(\.amplicon)
    }

    /// The record lines.
    public var notes: [String: String] {
        [
            "purity": String(format: "%.4f", purity),
            "completeness": String(format: "%.4f", completeness),
            "sharedMainGroups": String(sharedMainGroups),
            "ampliconsAtZero": String(ampliconsAtZero.count),
            "ampliconsUnder90Percent": String(ampliconsUnder90.count),
            "ampliconsOver110Percent": String(ampliconsOver110.count),
        ]
    }

    /// `bed-vs-denovo.tsv`: one row per BED amplicon, then `#` lines with the totals.
    public func tsv() -> String {
        var lines = ["amplicon\tbed_units\tmain_denovo_group\tmain_share\tdenovo_groups\tkept_bed\tkept_denovo"]
        for row in rows {
            lines.append([row.amplicon, String(row.bedUnits), row.mainGroup ?? "-", String(format: "%.4f", row.mainShare),
                          String(row.deNovoGroups), String(row.keptBED), String(row.keptDeNovo)].joined(separator: "\t"))
        }
        lines.append("# purity\t\(String(format: "%.4f", purity))")
        lines.append("# completeness\t\(String(format: "%.4f", completeness))")
        lines.append("# shared_main_groups\t\(sharedMainGroups)")
        lines.append("# amplicons_at_zero\t\(ampliconsAtZero.count)\t\(ampliconsAtZero.joined(separator: ","))")
        lines.append("# under_90_percent_of_min_cap_units\t\(ampliconsUnder90.count)\t\(ampliconsUnder90.joined(separator: ","))")
        lines.append("# over_110_percent_of_cap\t\(ampliconsOver110.count)\t\(ampliconsOver110.joined(separator: ","))")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The kept flags of one route's groups under the run's selection settings.
    static func kept(_ state: AmpliconBinningState, options: AmpliconDownsampleOptions) -> [Bool] {
        let groups = AmpliconGroupCompaction(state: state)
        let floor = options.qualityFloor
            ? (options.minMeanQuality ?? AmpliconDownsamplingDefaults.minMeanQuality(for: state.platform)) : nil
        let settings = AmpliconSelectionSettings(
            cap: options.cap, seed: options.seed, minMeanQuality: floor, minLengthFraction: options.minLengthFraction,
            maxLengthFraction: options.maxLengthFraction, unassigned: options.unassigned,
            unassignedWholeShare: AmpliconDownsamplingDefaults.unassignedWholeShare
        )
        return AmpliconSelector.select(table: state.table, groupOfUnit: groups.groupOfUnit, groupCount: groups.names.count,
                                       settings: settings).kept
    }
}
