// AmpliconGroupingStages.swift - The pipeline v3 grouping stages: read passes, centroid merge, recheck and span pool
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// A vsearch search of segments (run_pipeline_v3.sh:177-184, :230-242). `query+target+qstrand+ql+tl+caln+qrow+trow`
/// hold what the product-end rules read.
public struct AmpliconSegmentSearch: Sendable, Equatable {
    public let identity: Double
    public let queryCoverage: Double
    public let maxAccepts: Int
    public let maxRejects: Int

    /// Centroid segments against each other (`ccsearch`).
    public static let centroids = AmpliconSegmentSearch(
        identity: AmpliconDownsamplingDefaults.centroidSearchIdentity,
        queryCoverage: AmpliconDownsamplingDefaults.centroidSearchQueryCoverage,
        maxAccepts: AmpliconDownsamplingDefaults.centroidSearchMaxAccepts,
        maxRejects: AmpliconDownsamplingDefaults.centroidSearchMaxRejects
    )
    /// Leftover unit segments against the centroid segments (`unsearch`).
    public static let units = AmpliconSegmentSearch(
        identity: AmpliconDownsamplingDefaults.unitSearchIdentity,
        queryCoverage: AmpliconDownsamplingDefaults.unitSearchQueryCoverage,
        maxAccepts: AmpliconDownsamplingDefaults.unitSearchMaxAccepts,
        maxRejects: AmpliconDownsamplingDefaults.unitSearchMaxRejects
    )

    static let userFields = "query+target+qstrand+ql+tl+caln+qrow+trow"

    func arguments(query: URL, database: URL, against itself: Bool, out: URL, threads: Int) -> [String] {
        ["--usearch_global", query.path, "--db", database.path] + (itself ? ["--self"] : [])
            + ["--id", AmpliconSearchSettings.number(identity), "--iddef", "2", "--strand", "both", "--qmask", "none",
               "--dbmask", "none", "--query_cov", AmpliconSearchSettings.number(queryCoverage), "--maxaccepts",
               String(maxAccepts), "--maxrejects", String(maxRejects), "--threads", String(threads), "--userout", out.path,
               "--userfields", Self.userFields, "--quiet"]
    }
}

/// The scratch files the grouping stages share.
enum AmpliconGroupingFiles {
    static func grouping(_ context: AmpliconStageContext) -> URL { context.scratch.appendingPathComponent("centroid-groups.tsv") }
    static func segments(_ context: AmpliconStageContext) -> URL { context.scratch.appendingPathComponent("centroid-segments.fa") }
    static func hits(_ context: AmpliconStageContext) -> URL { context.scratch.appendingPathComponent("centroid-hits.tsv") }

    /// The labels and `;size=` of the centroids of `files`, in order, written into `out` as one file.
    static func gather(_ files: [URL], into out: URL) throws -> (order: [String], weights: [String: Int]) {
        let writer = try AmpliconByteWriter(url: out)
        var order: [String] = [], weights: [String: Int] = [:]
        for file in files {
            try AmpliconSequenceFile.forEach(file) { label, sequence in
                let id = AmpliconSegments.id(label)
                order.append(id)
                weights[id] = label.range(of: ";size=").flatMap { Int(label[$0.upperBound...].prefix { $0.isNumber }) } ?? 1
                try writer.fasta(label, sequence)
            }
        }
        try writer.close()
        return (order, weights)
    }

    /// Segments `centroids`, searches them against themselves and adds up the relations between them.
    static func relate(_ centroids: URL, order: [String], segments: URL, hits: URL, settings: AmpliconProductEndSettings,
                       state: inout AmpliconBinningState, context: AmpliconStageContext) async throws -> AmpliconCentroidJoin.Relations {
        try AmpliconSegments.write(centroids, to: segments, minSpacer: AmpliconDownsamplingDefaults.segmentMinSpacer)
        try await context.runTool(.vsearch, AmpliconSegmentSearch.centroids.arguments(
            query: segments, database: segments, against: true, out: hits, threads: context.threads
        ), state: &state)
        let labels = Set(order)
        return try AmpliconProductEndRules.aggregate(hits, settings: settings) { labels.contains($0) && labels.contains($1) }
    }
}

/// The centroid merge of A3: every centroid, discovery first and then each rescue round, joins the group of an earlier
/// centroid it shares a product end with (pass 1). The R1-half fallback and the span rule of A4 are its own rules, in
/// the order the script runs them, since each decides which centroids later ones may join. On by default (R-BIO-1).
public struct AmpliconCentroidJoinStage: AmpliconBinningStage {
    public let settings: AmpliconProductEndSettings
    public let enabled: Bool

    public init(settings: AmpliconProductEndSettings, enabled: Bool) {
        self.settings = settings
        self.enabled = enabled
    }

    public var name: String { "centroid merge" }
    public var isEnabled: Bool { enabled }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard isEnabled, let discovery = state.centroids, !state.groupNames.isEmpty else { return }
        let all = context.scratch.appendingPathComponent("centroids.all.fa")
        let (order, weights) = try AmpliconGroupingFiles.gather([discovery] + state.rescueRounds.map(\.centroids), into: all)
        let info = try await AmpliconGroupingFiles.relate(
            all, order: order, segments: AmpliconGroupingFiles.segments(context), hits: AmpliconGroupingFiles.hits(context),
            settings: settings, state: &state, context: context
        )
        let grouping = AmpliconCentroidJoin.firstPass(order: order, weights: weights,
                                                      units: AmpliconCentroidJoin.unitsPerCentroid(state), info: info,
                                                      settings: settings)
        try grouping.write(to: AmpliconGroupingFiles.grouping(context))
        AmpliconCentroidJoin.apply(grouping, to: &state)
        var relations: [String: Int] = [:]
        for place in grouping.places.values { relations[place.relation, default: 0] += 1 }
        state.notes["centroidMerge"] = relations.keys.sorted().map { "\($0)=\(relations[$0]!)" }.joined(separator: " ")
        state.notes["productEndSettings"] = settings.recordLine
    }
}

/// The empty-root recheck of A4 (`REVISIT`): pass 2 of the centroid merge, for roots that drew no member.
public struct AmpliconEmptyRootRecheckStage: AmpliconBinningStage {
    public let settings: AmpliconProductEndSettings
    public let enabled: Bool

    public init(settings: AmpliconProductEndSettings, enabled: Bool) {
        self.settings = settings
        self.enabled = enabled
    }

    public var name: String { "empty-root recheck" }
    public var isEnabled: Bool { enabled }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        let file = AmpliconGroupingFiles.grouping(context)
        guard isEnabled, FileManager.default.fileExists(atPath: file.path) else { return }
        var grouping = try AmpliconCentroidGrouping.read(file)
        let labels = Set(grouping.order)
        let info = try AmpliconProductEndRules.aggregate(AmpliconGroupingFiles.hits(context), settings: settings) {
            labels.contains($0) && labels.contains($1)
        }
        let moved = AmpliconCentroidJoin.recheckEmptyRoots(&grouping, info: info, settings: settings)
        try grouping.write(to: file)
        AmpliconCentroidJoin.apply(grouping, to: &state)
        state.notes["emptyRootRecheck"] = "\(moved) centroids moved"
    }
}

/// The span rule's pool (A4 change 2, `POOL_SPANS`): a span centroid's units go to the one capped `unassigned` group,
/// so no span group caps alone.
public struct AmpliconSpanPoolStage: AmpliconBinningStage {
    public let enabled: Bool

    public init(enabled: Bool) {
        self.enabled = enabled
    }

    public var name: String { "span pool" }
    public var isEnabled: Bool { enabled }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        let file = AmpliconGroupingFiles.grouping(context)
        guard isEnabled, FileManager.default.fileExists(atPath: file.path) else { return }
        var grouping = try AmpliconCentroidGrouping.read(file)
        let index = AmpliconClustering.groupIndex(state)
        var pooled = Set<Int32>()
        for label in grouping.order where grouping.places[label]?.isSpan == true {
            if let group = index[label] { pooled.insert(group) }
            grouping.places[label]?.group = AmpliconCentroidGrouping.unassigned
        }
        var units = 0
        state.groupOfUnit = state.groupOfUnit.map { group in
            guard group >= 0, pooled.contains(group) else { return group }
            units += 1
            return -1
        }
        try grouping.write(to: file)
        state.pooledGroups.formUnion(pooled)
        let chimeras = grouping.places.values.filter { $0.relation == "chimera" }.count
        state.notes["spanPool"] = "\(pooled.count) span centroids (\(chimeras) chimeras), \(units) units into unassigned"
    }
}

/// The read passes of A3 (`RELAX`): units no centroid took are placed by the product-end rules. The early pass runs
/// before rescue against the discovery groups, so a joined pair with a poor R2 does not seed a small rescue bin. The
/// late pass runs on what rescue left, against the final groups.
public struct AmpliconReadPassStage: AmpliconBinningStage {
    public enum Phase: Sendable, Equatable {
        case beforeRescue
        case afterRescue
    }

    public let phase: Phase
    public let settings: AmpliconProductEndSettings
    public let enabled: Bool
    /// The early pass groups the discovery centroids as the centroid merge, recheck and pool will.
    public let recheckEmptyRoots: Bool
    public let poolSpans: Bool

    public init(phase: Phase, settings: AmpliconProductEndSettings, enabled: Bool, recheckEmptyRoots: Bool, poolSpans: Bool) {
        self.phase = phase
        self.settings = settings
        self.enabled = enabled
        self.recheckEmptyRoots = recheckEmptyRoots
        self.poolSpans = poolSpans
    }

    public var name: String { phase == .beforeRescue ? "early read pass" : "late read pass" }
    public var isEnabled: Bool { enabled }

    public func run(_ state: inout AmpliconBinningState, context: AmpliconStageContext) async throws {
        guard isEnabled, let left = state.unassignedCopy, AmpliconSequenceFile.count(left) > 0 else { return }
        let stem = phase == .beforeRescue ? "early" : "late"
        let grouping: AmpliconCentroidGrouping
        let centroidSegments: URL
        switch phase {
        case .beforeRescue:
            guard let discovery = state.centroids, !state.groupNames.isEmpty else { return }
            let all = context.scratch.appendingPathComponent("\(stem).centroids.fa")
            let (order, weights) = try AmpliconGroupingFiles.gather([discovery], into: all)
            centroidSegments = context.scratch.appendingPathComponent("\(stem).cseg.fa")
            let info = try await AmpliconGroupingFiles.relate(
                all, order: order, segments: centroidSegments, hits: context.scratch.appendingPathComponent("\(stem).cc_hits.tsv"),
                settings: settings, state: &state, context: context
            )
            var discoveryGrouping = AmpliconCentroidJoin.firstPass(
                order: order, weights: weights, units: AmpliconCentroidJoin.unitsPerCentroid(state), info: info, settings: settings
            )
            if recheckEmptyRoots { AmpliconCentroidJoin.recheckEmptyRoots(&discoveryGrouping, info: info, settings: settings) }
            if poolSpans {
                for label in order where discoveryGrouping.places[label]?.isSpan == true {
                    discoveryGrouping.places[label]?.group = AmpliconCentroidGrouping.unassigned
                }
            }
            grouping = discoveryGrouping
        case .afterRescue:
            let file = AmpliconGroupingFiles.grouping(context)
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            grouping = try AmpliconCentroidGrouping.read(file)
            centroidSegments = AmpliconGroupingFiles.segments(context)
        }
        let unitSegments = context.scratch.appendingPathComponent("\(stem).useg.fa")
        try AmpliconSegments.write(left, to: unitSegments, minSpacer: AmpliconDownsamplingDefaults.segmentMinSpacer)
        let hits = context.scratch.appendingPathComponent("\(stem).un_hits.tsv")
        try await context.runTool(.vsearch, AmpliconSegmentSearch.units.arguments(
            query: unitSegments, database: centroidSegments, against: false, out: hits, threads: context.threads
        ), state: &state)
        let groupOf = grouping.places.mapValues(\.group)
        let info = try AmpliconProductEndRules.aggregate(hits, settings: settings) { _, target in groupOf[target] != nil }
        let placed = AmpliconCentroidJoin.placeUnits(info: info, groupOf: groupOf, groupOrder: grouping.readGroupOrder,
                                                     sizes: grouping.groupSizes, settings: settings)
        let index = AmpliconClustering.groupIndex(state)
        var taken = Set<Int>()
        for (unitLabel, group, via) in placed {
            guard let unit = Int(unitLabel), unit >= 0, unit < state.groupOfUnit.count else { continue }
            taken.insert(unit)
            // Early: the unit follows its centroid through every later grouping stage. Late: the groups are final.
            let target = phase == .beforeRescue ? index[via] : (group == AmpliconCentroidGrouping.unassigned ? nil : index[group])
            state.groupOfUnit[unit] = target ?? -1
        }
        let remaining = context.scratch.appendingPathComponent("\(stem).unassigned.fa")
        let writer = try AmpliconByteWriter(url: remaining)
        var count = 0
        try AmpliconSequenceFile.forEach(left) { label, sequence in
            if let unit = Int(AmpliconSegments.id(label)), taken.contains(unit) { return }
            count += 1
            try writer.fasta(label, sequence)
        }
        try writer.close()
        state.unassignedCopy = remaining
        state.notes["\(stem)ReadPass"] = "\(taken.count) units placed, \(count) left"
    }
}
