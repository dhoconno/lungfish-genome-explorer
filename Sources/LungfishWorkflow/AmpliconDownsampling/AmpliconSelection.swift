// AmpliconSelection.swift - The cap, the floor, the top-up and the unassigned rule, in pure Swift
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// The settings selection takes.
public struct AmpliconSelectionSettings: Sendable, Equatable {
    public var cap: Int
    public var seed: UInt64
    /// Nil turns the quality floor off (`--floor none`).
    public var minMeanQuality: Double?
    public var minLengthFraction: Double?
    public var maxLengthFraction: Double?
    public var unassigned: AmpliconUnassignedPolicy
    public var unassignedWholeShare: Double

    public init(cap: Int, seed: UInt64, minMeanQuality: Double?, minLengthFraction: Double?, maxLengthFraction: Double?,
                unassigned: AmpliconUnassignedPolicy, unassignedWholeShare: Double) {
        self.cap = cap
        self.seed = seed
        self.minMeanQuality = minMeanQuality
        self.minLengthFraction = minLengthFraction
        self.maxLengthFraction = maxLengthFraction
        self.unassigned = unassigned
        self.unassignedWholeShare = unassignedWholeShare
    }
}

/// The counts of one group, one row of `amplicons.tsv`.
public struct AmpliconGroupCount: Sendable, Equatable {
    /// The group index, -1 for `unassigned`.
    public let group: Int32
    public var unitsIn = 0
    public var droppedByQuality = 0
    public var droppedByLength = 0
    public var toppedUp = 0
    public var kept = 0
    /// Whether the group was over the cap and capped.
    public var isCapped = false

    public init(group: Int32) {
        self.group = group
    }
}

/// What selection kept.
public struct AmpliconSelection: Sendable, Equatable {
    /// Whether each unit is kept, by unit index.
    public let kept: [Bool]
    /// The counts of each group, by group index.
    public let groups: [AmpliconGroupCount]
    public let unassigned: AmpliconGroupCount
    /// The share of units in `unassigned`, 0 for empty input.
    public let unassignedShare: Double
    /// Whether `unassigned` was kept whole under the share rule.
    public let unassignedKeptWhole: Bool

    public var keptCount: Int { groups.reduce(unassigned.kept) { $0 + $1.kept } }
}

/// Keeps up to the cap in each group (Q-Q1, P-BIO K6, A1 select_reads.py).
///
/// A group at or under the cap keeps every unit. In an over-cap group the floor drops units first (mean quality under
/// the minimum, and length outside the fractions of the group mean when set), the survivors are ranked by
/// `amplicon-unit-key-v1` and the lowest `cap` keys stay. When fewer than `cap` survive, the dropped units top the group
/// up, best mean quality first and ties by key, so a group never ends below `min(cap, units in)`. The `unassigned` group
/// follows its policy: `cap` keeps it whole while it holds at most `unassignedWholeShare` of the units (Q-S4).
public enum AmpliconSelector {

    public static func select(table: AmpliconUnitTable, groupOfUnit: [Int32], groupCount: Int,
                              settings: AmpliconSelectionSettings) -> AmpliconSelection {
        precondition(groupOfUnit.count == table.count)
        let unitCount = table.count
        var counts = (0..<groupCount).map { AmpliconGroupCount(group: Int32($0)) }
        var unassigned = AmpliconGroupCount(group: -1)
        var lengthSums = [Double](repeating: 0, count: groupCount + 1)
        for unit in 0..<unitCount {
            let group = groupOfUnit[unit]
            if group < 0 {
                unassigned.unitsIn += 1
                lengthSums[groupCount] += Double(table.lengths[unit])
            } else {
                counts[Int(group)].unitsIn += 1
                lengthSums[Int(group)] += Double(table.lengths[unit])
            }
        }
        let share = unitCount == 0 ? 0 : Double(unassigned.unitsIn) / Double(unitCount)
        let keepUnassignedWhole = settings.unassigned == .keep
            || (settings.unassigned == .cap && share <= settings.unassignedWholeShare)

        // Which slot (group index, or groupCount for unassigned) is capped.
        var capped = counts.map { $0.unitsIn > settings.cap }
        capped.append(settings.unassigned == .cap && !keepUnassignedWhole && unassigned.unitsIn > settings.cap)
        let dropSlot = settings.unassigned == .drop ? groupCount : -1

        var kept = [Bool](repeating: false, count: unitCount)
        var survivors = [[(key: UInt64, unit: Int)]](repeating: [], count: groupCount + 1)
        var dropped = [[(quality: Float, key: UInt64, unit: Int)]](repeating: [], count: groupCount + 1)
        var droppedQuality = [Int](repeating: 0, count: groupCount + 1)
        var droppedLength = [Int](repeating: 0, count: groupCount + 1)

        for unit in 0..<unitCount {
            let slot = groupOfUnit[unit] < 0 ? groupCount : Int(groupOfUnit[unit])
            if slot == dropSlot { continue }
            guard capped[slot] else {
                kept[unit] = true
                continue
            }
            let total = slot == groupCount ? unassigned.unitsIn : counts[slot].unitsIn
            let mean = lengthSums[slot] / Double(max(1, total))
            let length = Double(table.lengths[unit])
            let quality = table.meanQualities[unit]
            let key = AmpliconUnitKey.key(idHash: table.idHashes[unit], seed: settings.seed)
            let shortOrLong = (settings.minLengthFraction.map { length < $0 * mean } ?? false)
                || (settings.maxLengthFraction.map { length > $0 * mean } ?? false)
            let lowQuality = settings.minMeanQuality.map { Double(quality) < $0 } ?? false
            if lowQuality || shortOrLong {
                if lowQuality { droppedQuality[slot] += 1 } else { droppedLength[slot] += 1 }
                dropped[slot].append((quality, key, unit))
            } else {
                survivors[slot].append((key, unit))
            }
        }

        var toppedUp = [Int](repeating: 0, count: groupCount + 1)
        for slot in 0...groupCount where capped[slot] {
            survivors[slot].sort { ($0.key, $0.unit) < ($1.key, $1.unit) }
            for entry in survivors[slot].prefix(settings.cap) { kept[entry.unit] = true }
            let short = settings.cap - min(settings.cap, survivors[slot].count)
            if short > 0 {
                dropped[slot].sort { ($0.quality, $1.key, $1.unit) > ($1.quality, $0.key, $0.unit) }
                for entry in dropped[slot].prefix(short) { kept[entry.unit] = true }
                toppedUp[slot] = min(short, dropped[slot].count)
            }
        }

        var keptPerSlot = [Int](repeating: 0, count: groupCount + 1)
        for unit in 0..<unitCount where kept[unit] {
            keptPerSlot[groupOfUnit[unit] < 0 ? groupCount : Int(groupOfUnit[unit])] += 1
        }
        for slot in 0..<groupCount {
            counts[slot].kept = keptPerSlot[slot]
            counts[slot].droppedByQuality = capped[slot] ? droppedQuality[slot] : 0
            counts[slot].droppedByLength = capped[slot] ? droppedLength[slot] : 0
            counts[slot].toppedUp = toppedUp[slot]
            counts[slot].isCapped = capped[slot]
        }
        unassigned.kept = keptPerSlot[groupCount]
        unassigned.droppedByQuality = capped[groupCount] ? droppedQuality[groupCount] : 0
        unassigned.droppedByLength = capped[groupCount] ? droppedLength[groupCount] : 0
        unassigned.toppedUp = toppedUp[groupCount]
        unassigned.isCapped = capped[groupCount]

        return AmpliconSelection(
            kept: kept, groups: counts, unassigned: unassigned, unassignedShare: share,
            unassignedKeptWhole: settings.unassigned != .drop && keepUnassignedWhole && unassigned.unitsIn > 0
        )
    }
}
