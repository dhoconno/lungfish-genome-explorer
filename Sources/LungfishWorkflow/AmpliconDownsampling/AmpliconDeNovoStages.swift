// AmpliconDeNovoStages.swift - Merge pairs, discover, assign, rescue, fold and centroid merge with vsearch
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation
import LungfishPortable

/// Reads a FASTA file one record at a time, a record's sequence lines joined.
final class AmpliconFASTARecordReader {
    private let lines: FASTQLineSource
    private var pendingLabel: String?
    private var records = 0

    init(url: URL) throws {
        lines = try FASTQLineSource(url: url)
    }

    func next() throws -> (label: String, sequence: [UInt8])? {
        records &+= 1
        if records & 0xFFFF == 0 { try Task.checkCancellation() }
        var label = pendingLabel
        pendingLabel = nil
        var sequence: [UInt8] = []
        while let line = try lines.next() {
            guard let first = line.first else { continue }
            if first == UInt8(ascii: ">") {
                let header = String(decoding: line.dropFirst(), as: UTF8.self)
                if label == nil {
                    label = header
                } else {
                    pendingLabel = header
                    break
                }
            } else {
                sequence.append(contentsOf: line)
            }
        }
        return label.map { ($0, sequence) }
    }
}

/// The de novo stages in order (plan, Stages; SCR sandbox run_pipeline.sh:91-165).
public enum AmpliconDeNovoStages {
    public static func make(options: AmpliconDownsampleOptions, platform: AmpliconPlatform) -> [any AmpliconBinningStage] {
        let identity = options.identity ?? AmpliconDownsamplingDefaults.identity(for: platform)
        let search = AmpliconSearchSettings(
            identity: identity, queryCoverage: options.queryCoverage,
            targetCoverage: AmpliconDownsamplingDefaults.targetCoverage,
            maxAccepts: AmpliconDownsamplingDefaults.assignMaxAccepts, maxRejects: AmpliconDownsamplingDefaults.maxRejects
        )
        // Pipeline v3 (SCR sandbox run_pipeline_v3.sh, A4): the early read pass sits between assignment and rescue, and
        // the centroid merge, its empty-root recheck, the span pool and the late read pass follow rescue.
        typealias D = AmpliconDownsamplingDefaults
        let product = AmpliconProductEndSettings.defaults(for: platform)
        let grouping = D.productEndGrouping
        let readPass = { (phase: AmpliconReadPassStage.Phase) in
            AmpliconReadPassStage(phase: phase, settings: product, enabled: grouping && D.relaxedReadPasses,
                                  recheckEmptyRoots: D.revisitMemberlessRoots, poolSpans: D.poolSpansIntoUnassigned)
        }
        return [
            AmpliconMergePairsStage(allowStagger: D.mergeAllowStagger, unmerged: options.unmerged,
                                    joinSpacer: D.joinSpacer, minUnitLength: D.minUnitLength),
            AmpliconDiscoverStage(search: search, sampleUnits: options.discoverySampleUnits,
                                  minCentroidSize: options.minCentroidSize),
            AmpliconAssignStage(search: search),
            readPass(.beforeRescue),
            AmpliconRescueStage(search: search, rounds: options.rescueRounds, minCentroidSize: options.minCentroidSize),
            AmpliconFoldStage(identity: options.foldIdentity, queryCoverage: options.queryCoverage),
            // R-BIO-4 items 4 and 5: partial units meet every centroid, and tied units wait for the final groups.
            AmpliconFinalReassignStage(search: search, targetShare: D.partialHitTargetShare),
            AmpliconCentroidJoinStage(settings: product, enabled: grouping),
            AmpliconEmptyRootRecheckStage(settings: product, enabled: grouping && D.revisitMemberlessRoots),
            AmpliconSpanPoolStage(enabled: grouping && D.poolSpansIntoUnassigned),
            AmpliconTiedUnitStage(policy: D.tiedUnitPolicy),
            // R-BIO-6 Q1 (b): a pooled product of its own forms its group before the late read pass.
            AmpliconPoolRescueStage(rescue: .defaults(identity: identity, minSize: options.minCentroidSize), product: product,
                                    enabled: grouping && D.poolRescue),
            readPass(.afterRescue),
            AmpliconCentroidMergeStage(identity: options.centroidMergeIdentity),
        ]
    }
}

/// The vsearch search settings the clustering stages share.
public struct AmpliconSearchSettings: Sendable, Equatable {
    public let identity: Double
    public let queryCoverage: Double
    public let targetCoverage: Double
    public let maxAccepts: Int
    public let maxRejects: Int

    func common(threads: Int) -> [String] {
        ["--id", Self.number(identity), "--iddef", String(AmpliconDownsamplingDefaults.identityDefinition),
         "--strand", "both", "--query_cov", Self.number(queryCoverage), "--target_cov", Self.number(targetCoverage),
         "--qmask", "none", "--minseqlength", String(AmpliconDownsamplingDefaults.minUnitLength),
         "--threads", String(threads)]
    }

    static func number(_ value: Double) -> String { String(format: "%.4g", value) }
}

/// Merges each pair with vsearch, stagger allowed, and joins what does not merge (Layouts). Single reads pass through.
public struct AmpliconMergePairsStage: AmpliconBinningStage {
    public let allowStagger: Bool
    public let unmerged: AmpliconUnmergedPairMode
    public let joinSpacer: Int
    public let minUnitLength: Int

    public init(allowStagger: Bool, unmerged: AmpliconUnmergedPairMode, joinSpacer: Int, minUnitLength: Int) {
        self.allowStagger = allowStagger
        self.unmerged = unmerged
        self.joinSpacer = joinSpacer
        self.minUnitLength = minUnitLength
    }

    public var name: String { "merge pairs" }
    public var isEnabled: Bool { true }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard state.table.layout.isPaired else { return }
        // Interleaved pairs are split into two files first, so they merge exactly as the same pairs in two files do and
        // the kept set does not depend on the layout (L2 continuation finding, S2).
        let mates: [URL]
        switch state.relabelledReads.count {
        case 2: mates = state.relabelledReads
        case 1: mates = try Self.deinterleave(state.relabelledReads[0], into: context.scratch)
        default: return
        }
        defer { if state.relabelledReads.count == 1 { for url in mates { try? FileManager.default.removeItem(at: url) } } }
        let merged = context.scratch.appendingPathComponent("merged.fa")
        let forward = context.scratch.appendingPathComponent("notmerged_R1.fa")
        let reverse = context.scratch.appendingPathComponent("notmerged_R2.fa")
        var arguments = ["--fastq_mergepairs", mates[0].path, "--reverse", mates[1].path]
        if allowStagger { arguments.append("--fastq_allowmergestagger") }
        arguments += ["--fastq_qmax", "93", "--fastaout", merged.path, "--fastaout_notmerged_fwd", forward.path,
                      "--fastaout_notmerged_rev", reverse.path, "--fasta_width", "0", "--threads", String(context.threads),
                      "--quiet"]
        try await context.runTool(.vsearch, arguments, state: &state)

        let copy = context.scratch.appendingPathComponent("units.fa")
        let writer = try AmpliconByteWriter(url: copy)
        try AmpliconSequenceFile.forEach(merged) { label, sequence in
            if sequence.count >= minUnitLength { try writer.fasta(label, sequence) }
        }
        try joinUnmerged(forward: forward, reverse: reverse, into: writer)
        try writer.close()
        for url in [merged, forward, reverse] { try? FileManager.default.removeItem(at: url) }
        state.clusteringCopy = copy
    }

    /// Writes the records of an interleaved relabelled copy into an R1 and an R2 file, four lines a record, in turn.
    static func deinterleave(_ copy: URL, into scratch: URL) throws -> [URL] {
        let files = [scratch.appendingPathComponent("interleaved_R1.fastq"), scratch.appendingPathComponent("interleaved_R2.fastq")]
        let writers = try files.map(AmpliconByteWriter.init(url:))
        let reader = try FASTQLineSource(url: copy)
        var line = 0
        while let text = try reader.next() {
            if line & 0x3FFFF == 0 { try Task.checkCancellation() }
            try writers[(line / 4) % 2].append(text + [0x0A])
            line += 1
        }
        for writer in writers { try writer.close() }
        return files
    }

    /// The words when vsearch's two unmerged files do not hold the same units in the same order.
    static let outOfStep = AmpliconDownsampleError.failed(
        "vsearch wrote the unmerged mates out of step, so nothing was clustered. Run the command again, and report it if it fails the same way."
    )

    /// Streams the two unmerged files in step, one record of each at a time, so no whole file is held (review L1, SF3).
    /// Mates pair by label through ``FASTQReadLayoutClassifier/areMates(_:_:)``, and a mismatch or a file that ends
    /// first fails the stage instead of joining a read to another unit's mate.
    func joinUnmerged(forward: URL, reverse: URL, into writer: AmpliconByteWriter) throws {
        let forwardRecords = try AmpliconFASTARecordReader(url: forward)
        let reverseRecords = try AmpliconFASTARecordReader(url: reverse)
        while let first = try forwardRecords.next() {
            guard let second = try reverseRecords.next(), FASTQReadLayoutClassifier.areMates(first.label, second.label) else {
                throw Self.outOfStep
            }
            let joined = unmerged == .join ? Self.join(first.sequence, second.sequence, spacer: joinSpacer) : first.sequence
            if joined.count >= minUnitLength { try writer.fasta(first.label, joined) }
        }
        if try reverseRecords.next() != nil { throw Self.outOfStep }
    }

    /// R1, `spacer` Ns, then the reverse complement of R2.
    public static func join(_ r1: [UInt8], _ r2: [UInt8], spacer: Int) -> [UInt8] {
        r1 + Array(repeating: UInt8(ascii: "N"), count: spacer) + reverseComplement(r2)
    }

    static func reverseComplement(_ sequence: [UInt8]) -> [UInt8] {
        sequence.reversed().map { base in
            switch base {
            case UInt8(ascii: "A"): return UInt8(ascii: "T")
            case UInt8(ascii: "T"): return UInt8(ascii: "A")
            case UInt8(ascii: "C"): return UInt8(ascii: "G")
            case UInt8(ascii: "G"): return UInt8(ascii: "C")
            case UInt8(ascii: "a"): return UInt8(ascii: "t")
            case UInt8(ascii: "t"): return UInt8(ascii: "a")
            case UInt8(ascii: "c"): return UInt8(ascii: "g")
            case UInt8(ascii: "g"): return UInt8(ascii: "c")
            default: return UInt8(ascii: "N")
            }
        }
    }
}

/// Clusters the lowest `sampleUnits` keys, written in ascending key order, and keeps centroids of at least
/// `minCentroidSize` units. Each centroid starts a group.
public struct AmpliconDiscoverStage: AmpliconBinningStage {
    public let search: AmpliconSearchSettings
    public let sampleUnits: Int
    public let minCentroidSize: Int

    public var name: String { "discover" }
    public var isEnabled: Bool { true }

    /// The eligible units with the lowest keys, in ascending key order (ties by unit index).
    public static func lowestKeyUnits(keys: [UInt64], eligible: [Bool], limit: Int) -> [Int] {
        var candidates = keys.indices.filter { eligible[$0] }
        candidates.sort { (keys[$0], $0) < (keys[$1], $1) }
        return Array(candidates.prefix(limit))
    }

    /// The units of `lowestKeyUnits` with their sequences, read from `url` in one pass (SCR D1, fix item 3). A unit is
    /// eligible when its label is a unit index below `keys.count` and its sequence has at least
    /// ``AmpliconDownsamplingDefaults/minUnitLength`` bases. A max-heap holds the `limit` lowest (key, unit) pairs seen so
    /// far, so the pass keeps at most `limit` sequences and never the file.
    static func lowestKeySample(_ url: URL, keys: [UInt64], limit: Int) throws -> [(unit: Int, sequence: [UInt8])] {
        guard limit > 0 else { return [] }
        var heap = AmpliconLowestKeyHeap(limit: limit)
        try AmpliconSequenceFile.forEach(url) { label, sequence in
            guard let unit = Int(label), unit >= 0, unit < keys.count,
                  sequence.count >= AmpliconDownsamplingDefaults.minUnitLength else { return }
            heap.offer(key: keys[unit], unit: unit, sequence: sequence)
        }
        return heap.ascending()
    }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard let copy = state.clusteringCopy else { return }
        let discovery = context.scratch.appendingPathComponent("discovery.fa")
        let sampled: Int
        do {
            // Scoped, so the sample's sequences are freed before vsearch clusters them.
            let sample = try Self.lowestKeySample(copy, keys: state.allKeys, limit: sampleUnits)
            guard !sample.isEmpty else { return }
            try AmpliconSequenceFile.writeFASTA(sample.map { (String($0.unit), $0.sequence) }, to: discovery)
            sampled = sample.count
        }
        let centroids = try await AmpliconClustering.cluster(
            discovery, prefix: "C", stem: "discovery", search: search, minSize: minCentroidSize, state: &state, context: context
        )
        for record in try AmpliconSequenceFile.read(centroids) {
            _ = state.addGroup(named: AmpliconVsearchOutput.label(record.label))
        }
        state.centroids = centroids
        state.notes["discoveryUnits"] = String(sampled)
        state.notes["discoveryCentroids"] = String(state.groupNames.count)
    }
}

/// The `limit` entries with the lowest (key, unit) of those offered, with their sequences. A binary max-heap on
/// (key, unit), so an offer costs O(log limit) and the order matches ``AmpliconDiscoverStage/lowestKeyUnits(keys:eligible:limit:)``.
struct AmpliconLowestKeyHeap {
    private struct Entry {
        let key: UInt64
        let unit: Int
        let sequence: [UInt8]

        func isBelow(_ other: Entry) -> Bool { (key, unit) < (other.key, other.unit) }
    }

    let limit: Int
    private var entries: [Entry] = []

    init(limit: Int) {
        self.limit = max(0, limit)
        entries.reserveCapacity(min(self.limit, 1 << 20))
    }

    mutating func offer(key: UInt64, unit: Int, sequence: [UInt8]) {
        let entry = Entry(key: key, unit: unit, sequence: sequence)
        if entries.count < limit {
            entries.append(entry)
            siftUp(entries.count - 1)
        } else if let top = entries.first, entry.isBelow(top) {
            entries[0] = entry
            siftDown(0)
        }
    }

    /// The kept entries in ascending (key, unit) order.
    func ascending() -> [(unit: Int, sequence: [UInt8])] {
        entries.sorted { $0.isBelow($1) }.map { ($0.unit, $0.sequence) }
    }

    private mutating func siftUp(_ start: Int) {
        var child = start
        while child > 0 {
            let parent = (child - 1) / 2
            guard entries[parent].isBelow(entries[child]) else { return }
            entries.swapAt(parent, child)
            child = parent
        }
    }

    private mutating func siftDown(_ start: Int) {
        var parent = start
        while true {
            var largest = parent
            for child in [2 * parent + 1, 2 * parent + 2] where child < entries.count && entries[largest].isBelow(entries[child]) {
                largest = child
            }
            guard largest != parent else { return }
            entries.swapAt(parent, largest)
            parent = largest
        }
    }
}

/// derep, cluster and keep by size, the steps discovery and each rescue round share.
enum AmpliconClustering {
    static func cluster(_ input: URL, prefix: String, stem: String, search: AmpliconSearchSettings, minSize: Int,
                        state: inout AmpliconBinningState, context: AmpliconStageContext) async throws -> URL {
        let unique = context.scratch.appendingPathComponent("\(stem).uniq.fa")
        let all = context.scratch.appendingPathComponent("\(stem).centroids.all.fa")
        let kept = context.scratch.appendingPathComponent("\(stem).centroids.fa")
        try await context.runTool(.vsearch, ["--derep_fulllength", input.path, "--sizeout", "--minseqlength",
                                             String(AmpliconDownsamplingDefaults.minUnitLength), "--output", unique.path, "--quiet"],
                                  state: &state)
        try await context.runTool(.vsearch, ["--cluster_size", unique.path, "--sizein", "--sizeout"]
                                    + search.common(threads: context.threads) + ["--centroids", all.path, "--quiet"],
                                  state: &state)
        try await context.runTool(.vsearch, ["--sortbysize", all.path, "--minsize", String(minSize), "--relabel", prefix,
                                             "--sizeout", "--output", kept.path, "--quiet"], state: &state)
        for url in [unique, all] { try? FileManager.default.removeItem(at: url) }
        return kept
    }

    /// The fields every unit search writes (R-BIO-4 item 3).
    static let hitFields = "query+target+ids+tcov"

    /// The search arguments of assignment, rescue and the final reassign: every hit up to `maxAccepts`.
    static func searchArguments(_ query: URL, database: URL, hits: URL, search: AmpliconSearchSettings,
                                threads: Int) -> [String] {
        ["--usearch_global", query.path, "--db", database.path] + search.common(threads: threads)
            + ["--dbmask", "none", "--maxaccepts", String(search.maxAccepts), "--maxrejects", String(search.maxRejects),
               "--maxhits", String(search.maxAccepts), "--userout", hits.path, "--userfields", hitFields]
    }

    /// Assigns the units of `query` to `database` and returns the file of units left. Each unit takes the group of its
    /// best `ids`; a unit whose best `ids` tie on two groups is held in `tiedGroups` until the grouping is final.
    static func assign(_ query: URL, to database: URL, stem: String, search: AmpliconSearchSettings,
                       groupIndex: [String: Int32], state: inout AmpliconBinningState,
                       context: AmpliconStageContext) async throws -> URL {
        let hits = context.scratch.appendingPathComponent("\(stem).hits.tsv")
        let left = context.scratch.appendingPathComponent("\(stem).unassigned.fa")
        try await context.runTool(.vsearch, searchArguments(query, database: database, hits: hits, search: search,
                                                            threads: context.threads)
                                    + ["--notmatched", left.path, "--quiet"], state: &state)
        try readBestHits(hits, groupIndex: groupIndex) { unit, groups, cover in
            guard unit < state.groupOfUnit.count, state.groupOfUnit[unit] < 0 else { return }
            state.groupOfUnit[unit] = groups[0]
            state.hitTargetCover[unit] = Float(cover)
            if groups.count > 1 { state.tiedGroups[unit] = groups }
        }
        try? FileManager.default.removeItem(at: hits)
        return left
    }

    /// Streams a `query+target+ids+tcov` file line by line, so 7 M hit lines are never one string (review L1, SF3),
    /// and calls `body` with each unit's best groups and `tcov`. vsearch writes the hits of one query together.
    static func readBestHits(_ url: URL, groupIndex: [String: Int32],
                             _ body: (_ unit: Int, _ groups: [Int32], _ targetCover: Double) throws -> Void) throws {
        let reader = try FASTQLineSource(url: url)
        var current = -1
        var hits: [(target: String, ids: Int, targetCover: Double)] = []
        func flush() throws {
            if current >= 0, let best = AmpliconVsearchOutput.best(hits, groupIndex: groupIndex) {
                try body(current, best.groups, best.targetCover)
            }
            hits.removeAll(keepingCapacity: true)
        }
        var lines = 0
        while let line = try reader.next() {
            lines &+= 1
            if lines & 0xFFFF == 0 { try Task.checkCancellation() }
            guard let hit = AmpliconVsearchOutput.parseScoredHit(String(decoding: line, as: UTF8.self)) else { continue }
            if hit.unit != current {
                try flush()
                current = hit.unit
            }
            hits.append((hit.target, hit.ids, hit.targetCover))
        }
        try flush()
    }

    static func groupIndex(_ state: AmpliconBinningState) -> [String: Int32] {
        var index: [String: Int32] = [:]
        for (offset, name) in state.groupNames.enumerated() where index[name] == nil { index[name] = Int32(offset) }
        return index
    }
}

/// Streams every unit against the discovery centroids.
public struct AmpliconAssignStage: AmpliconBinningStage {
    public let search: AmpliconSearchSettings
    public var name: String { "assign" }
    public var isEnabled: Bool { true }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard let copy = state.clusteringCopy else { return }
        guard let centroids = state.centroids, !state.groupNames.isEmpty else {
            state.unassignedCopy = copy
            return
        }
        state.unassignedCopy = try await AmpliconClustering.assign(
            copy, to: centroids, stem: "assign0", search: search, groupIndex: AmpliconClustering.groupIndex(state),
            state: &state, context: context
        )
    }
}

/// Clusters what assignment left, in ascending key order, and assigns it to the new centroids, round by round.
public struct AmpliconRescueStage: AmpliconBinningStage {
    public let search: AmpliconSearchSettings
    public let rounds: Int
    public let minCentroidSize: Int
    public var name: String { "rescue" }
    public var isEnabled: Bool { rounds > 0 }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard isEnabled else { return }
        for round in 1...rounds {
            guard let left = state.unassignedCopy else { break }
            var records = (try? AmpliconSequenceFile.read(left)) ?? []
            guard records.count >= minCentroidSize else { break }
            let keys = state.allKeys
            records.sort { (keys[Int($0.label) ?? 0], $0.label) < (keys[Int($1.label) ?? 0], $1.label) }
            let sorted = context.scratch.appendingPathComponent("rescue\(round).sorted.fa")
            try AmpliconSequenceFile.writeFASTA(records, to: sorted)
            let unitsIn = records.count
            records = []
            let centroids = try await AmpliconClustering.cluster(
                sorted, prefix: "R\(round)C", stem: "rescue\(round)", search: search, minSize: minCentroidSize,
                state: &state, context: context
            )
            let names = try AmpliconSequenceFile.read(centroids).map { AmpliconVsearchOutput.label($0.label) }
            state.notes["rescue\(round)"] = "\(unitsIn) units in, \(names.count) new centroids"
            guard !names.isEmpty else { break }
            let first = Int32(state.groupNames.count)
            for name in names { _ = state.addGroup(named: name) }
            state.rescueRounds.append(AmpliconRescueRound(round: round, centroids: centroids, firstGroup: first, groupCount: names.count))
            state.unassignedCopy = try await AmpliconClustering.assign(
                sorted, to: centroids, stem: "rescue\(round)", search: search,
                groupIndex: AmpliconClustering.groupIndex(state), state: &state, context: context
            )
        }
    }
}

/// Folds each rescue round's centroids into an earlier group they match at the fold identity.
public struct AmpliconFoldStage: AmpliconBinningStage {
    public let identity: Double
    public let queryCoverage: Double
    public var name: String { "fold" }
    public var isEnabled: Bool { identity > 0 }

    /// The group a group ends in after following the fold chain.
    public static func resolve(_ group: Int32, in folded: [Int32: Int32]) -> Int32 {
        var current = group
        var steps = 0
        while let next = folded[current], next != current, steps < folded.count + 1 {
            current = next
            steps += 1
        }
        return current
    }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard isEnabled, let discovery = state.centroids else { return }
        var earlier = [discovery]
        let index = AmpliconClustering.groupIndex(state)
        for round in state.rescueRounds {
            let database = context.scratch.appendingPathComponent("fold\(round.round).db.fa")
            try AmpliconSequenceFile.writeFASTA(try earlier.flatMap { try AmpliconSequenceFile.read($0) }, to: database)
            let out = context.scratch.appendingPathComponent("fold\(round.round).tsv")
            try await context.runTool(.vsearch, [
                "--usearch_global", round.centroids.path, "--db", database.path, "--id", AmpliconSearchSettings.number(identity),
                "--iddef", String(AmpliconDownsamplingDefaults.identityDefinition), "--strand", "both", "--query_cov",
                AmpliconSearchSettings.number(queryCoverage), "--qmask", "none", "--dbmask", "none", "--minseqlength",
                String(AmpliconDownsamplingDefaults.minUnitLength), "--threads", String(context.threads), "--maxaccepts", "1",
                "--maxhits", "1", "--userout", out.path, "--userfields", "query+target", "--quiet",
            ], state: &state)
            for pair in AmpliconVsearchOutput.parsePairs(try String(contentsOf: out, encoding: .utf8)) {
                if let from = index[pair.query], let to = index[pair.target], from != to { state.foldedInto[from] = to }
            }
            earlier.append(round.centroids)
        }
        state.groupOfUnit = state.groupOfUnit.map { $0 < 0 ? $0 : Self.resolve($0, in: state.foldedInto) }
        state.notes["folded"] = String(state.foldedInto.count)
    }
}

/// R-BIO-4 item 4: units whose best hit covered under `targetShare` of its centroid are searched again against the
/// centroids of discovery and every rescue round in one database, so a partial product meets the centroids found after
/// it was assigned and its group depends on the final centroid set, not on which centroids the sample made first.
public struct AmpliconFinalReassignStage: AmpliconBinningStage {
    public let search: AmpliconSearchSettings
    public let targetShare: Double

    public init(search: AmpliconSearchSettings, targetShare: Double) {
        self.search = search
        self.targetShare = targetShare
    }

    public var name: String { "final reassign" }
    public var isEnabled: Bool { targetShare > 0 }

    /// The units searched again: placed by a hit that covered under `targetShare` of its centroid.
    public static func partialUnits(groupOfUnit: [Int32], hitTargetCover: [Float], targetShare: Double) -> Set<Int> {
        let share = Float(targetShare)
        var units = Set<Int>()
        for unit in groupOfUnit.indices where groupOfUnit[unit] >= 0 && hitTargetCover[unit] >= 0
            && hitTargetCover[unit] < share {
            units.insert(unit)
        }
        return units
    }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard isEnabled, let copy = state.clusteringCopy, let discovery = state.centroids else { return }
        let partial = Self.partialUnits(groupOfUnit: state.groupOfUnit, hitTargetCover: state.hitTargetCover,
                                        targetShare: targetShare)
        state.notes["finalReassign"] = "0 partial units"
        guard !partial.isEmpty else { return }
        let query = context.scratch.appendingPathComponent("final.query.fa")
        let writer = try AmpliconByteWriter(url: query)
        try AmpliconSequenceFile.forEach(copy) { label, sequence in
            if let unit = Int(label), partial.contains(unit) { try writer.fasta(label, sequence) }
        }
        try writer.close()
        let database = context.scratch.appendingPathComponent("final.db.fa")
        _ = try AmpliconGroupingFiles.gather([discovery] + state.rescueRounds.map(\.centroids), into: database)
        let hits = context.scratch.appendingPathComponent("final.hits.tsv")
        try await context.runTool(.vsearch, AmpliconClustering.searchArguments(
            query, database: database, hits: hits, search: search, threads: context.threads
        ) + ["--quiet"], state: &state)
        let index = AmpliconClustering.groupIndex(state)
        var moved = 0, tied = 0
        try AmpliconClustering.readBestHits(hits, groupIndex: index) { unit, groups, cover in
            guard partial.contains(unit) else { return }
            var resolved: [Int32] = []
            for group in groups.map({ AmpliconFoldStage.resolve($0, in: state.foldedInto) }) where !resolved.contains(group) {
                resolved.append(group)
            }
            if resolved[0] != state.groupOfUnit[unit] { moved += 1 }
            state.groupOfUnit[unit] = resolved[0]
            state.hitTargetCover[unit] = Float(cover)
            state.tiedGroups[unit] = resolved.count > 1 ? resolved : nil
            if resolved.count > 1 { tied += 1 }
        }
        for url in [query, database, hits] { try? FileManager.default.removeItem(at: url) }
        state.notes["finalReassign"] = "\(partial.count) partial units searched again, \(moved) moved, \(tied) tied"
    }
}

/// R-BIO-4 item 5: a unit whose best hits tied on centroids that the grouping leaves in different groups, or in a span
/// pooled into `unassigned`, goes to the capped `unassigned` group. Its group never rests on length, k-mer order or
/// group size. Runs after the span pool, when the groups are final.
public struct AmpliconTiedUnitStage: AmpliconBinningStage {
    public let policy: AmpliconTiedUnitPolicy

    public init(policy: AmpliconTiedUnitPolicy) {
        self.policy = policy
    }

    public var name: String { "tied units" }
    public var isEnabled: Bool { true }

    /// The final group of a tied unit: the one group all its centroids end in, else -1 (`unassigned`).
    /// With `skipPooled`, a pooled candidate (a span or a chimera) is no group: the candidates left decide, and the unit
    /// goes to `unassigned` only when they end in two groups or none is left.
    public static func resolve(_ groups: [Int32], foldedInto: [Int32: Int32], pooled: Set<Int32>,
                               skipPooled: Bool = AmpliconDownsamplingDefaults.tiedUnitSkipsPooledSpans) -> Int32 {
        var final: Int32?
        for group in groups {
            let root = AmpliconFoldStage.resolve(group, in: foldedInto)
            let place: Int32 = pooled.contains(root) || pooled.contains(group) ? -1 : root
            if skipPooled && place < 0 { continue }
            if let final, final != place { return -1 }
            final = place
        }
        return final ?? -1
    }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard !state.tiedGroups.isEmpty else { return }
        var pooled = 0
        for (unit, groups) in state.tiedGroups where unit < state.groupOfUnit.count {
            switch policy {
            case .poolUnassigned:
                let group = Self.resolve(groups, foldedInto: state.foldedInto, pooled: state.pooledGroups)
                if group < 0 { pooled += 1 }
                state.groupOfUnit[unit] = group
            }
        }
        state.notes["tiedUnits"] = "\(state.tiedGroups.count) units tied, \(pooled) into unassigned"
    }
}

/// L1's identity merge: clusters the discovery centroids at `identity` and folds their groups. An advanced option
/// (`--centroid-merge-identity`), off by default, and an off stage passes its input through. A3's centroid merge is
/// ``AmpliconCentroidJoinStage``.
public struct AmpliconCentroidMergeStage: AmpliconBinningStage {
    public let identity: Double?

    public init(identity: Double?) {
        self.identity = identity
    }

    public var name: String { "identity merge" }
    public var isEnabled: Bool { (identity ?? 0) > 0 }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard isEnabled, let identity, let centroids = state.centroids, state.groupNames.count > 1 else { return }
        let clusters = context.scratch.appendingPathComponent("centroid-merge.uc")
        try await context.runTool(.vsearch, [
            "--cluster_size", centroids.path, "--sizein", "--id", AmpliconSearchSettings.number(identity), "--iddef",
            String(AmpliconDownsamplingDefaults.identityDefinition), "--strand", "both", "--qmask", "none",
            "--threads", String(context.threads), "--uc", clusters.path, "--quiet",
        ], state: &state)
        let index = AmpliconClustering.groupIndex(state)
        for line in try String(contentsOf: clusters, encoding: .utf8).split(separator: "\n") {
            let fields = line.split(separator: "\t")
            guard fields.count >= 10, fields[0] == "H" else { continue }
            if let from = index[AmpliconVsearchOutput.label(fields[8])], let to = index[AmpliconVsearchOutput.label(fields[9])],
               from != to {
                state.foldedInto[from] = to
            }
        }
        state.groupOfUnit = state.groupOfUnit.map { $0 < 0 ? $0 : AmpliconFoldStage.resolve($0, in: state.foldedInto) }
    }
}
