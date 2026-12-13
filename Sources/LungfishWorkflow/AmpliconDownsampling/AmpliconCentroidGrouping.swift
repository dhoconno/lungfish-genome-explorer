// AmpliconCentroidGrouping.swift - Pipeline v3 grouping: the centroid join, its two passes and the read passes
// Copyright (c) 2026 Lungfish Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// One centroid's place after the product-end grouping: `groups.tsv` of group_centroids_v3.py, plus what the later
/// stages need.
struct AmpliconCentroidPlace: Equatable {
    var group: String
    /// root, same, dep, half or span. The empty-root recheck adds `2`.
    var relation: String
    var qf: Double
    var tf: Double
    var via: String
    var eligible: Bool
    /// The centroid's `;size=`.
    var weight: Int
    /// Units assigned to the centroid before grouping, which size its group in the read passes.
    var units: Int

    /// A span, a span of the recheck, or a chimera: each goes to the capped `unassigned` group.
    var isSpan: Bool { relation == "span" || relation == "span2" || relation == "chimera" }
}

/// The grouping of every centroid in priority order (discovery by size, then each rescue round), kept in scratch
/// between the stages that build it.
struct AmpliconCentroidGrouping: Equatable {
    static let unassigned = "unassigned"
    static let header = "label\tgroup\trelation\tqf\ttf\tvia\teligible\tweight\tunits"

    var order: [String]
    var places: [String: AmpliconCentroidPlace]

    /// The group order of the first pass: each root and span by its place in `order`.
    var firstPassGroupOrder: [String: Int] {
        var order: [String: Int] = [:]
        for (index, label) in self.order.enumerated() where ["root", "span"].contains(places[label]?.relation) {
            order[label] = index
        }
        return order
    }

    /// The group order of the read passes: each group by the first centroid that holds it.
    var readGroupOrder: [String: Int] {
        var order: [String: Int] = [:]
        for label in self.order { if let group = places[label]?.group, order[group] == nil { order[group] = order.count } }
        return order
    }

    /// Units per group, summed over the group's centroids.
    var groupSizes: [String: Int] {
        var sizes: [String: Int] = [:]
        for place in places.values { sizes[place.group, default: 0] += place.units }
        return sizes
    }

    func write(to url: URL) throws {
        var text = Self.header + "\n"
        for label in order {
            guard let p = places[label] else { continue }
            text += "\(label)\t\(p.group)\t\(p.relation)\t\(String(format: "%.3f", p.qf))\t\(String(format: "%.3f", p.tf))\t"
                + "\(p.via)\t\(p.eligible ? 1 : 0)\t\(p.weight)\t\(p.units)\n"
        }
        try Data(text.utf8).write(to: url)
    }

    static func read(_ url: URL) throws -> AmpliconCentroidGrouping {
        var grouping = AmpliconCentroidGrouping(order: [], places: [:])
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 9 else { continue }
            grouping.order.append(f[0])
            grouping.places[f[0]] = AmpliconCentroidPlace(
                group: f[1], relation: f[2], qf: Double(f[3]) ?? 0, tf: Double(f[4]) ?? 0, via: f[5], eligible: f[6] == "1",
                weight: Int(f[7]) ?? 1, units: Int(f[8]) ?? 0
            )
        }
        return grouping
    }
}

/// The centroid join of group_centroids_v3.py `group`, as two passes over the centroids in priority order.
enum AmpliconCentroidJoin {
    typealias Relations = [AmpliconProductEndRules.PairKey: AmpliconPairRelation]
    typealias Target = (label: String, relation: AmpliconPairRelation)

    enum Verdict {
        case join(AmpliconGroupCandidate, String)
        case tie(AmpliconGroupCandidate)
        case span(cover: Double, start: String, end: String)
        case none
    }

    /// Each centroid's targets, in priority order.
    static func targetsByCentroid(_ info: Relations, position: [String: Int]) -> [String: [Target]] {
        var targets: [String: [Target]] = [:]
        for (key, relation) in info where position[key.target] != nil { targets[key.query, default: []].append((key.target, relation)) }
        for key in Array(targets.keys) { targets[key]?.sort { position[$0.label]! < position[$1.label]! } }
        return targets
    }

    /// The product-end join, then the R1-half fallback, then the span rule. A dep or same relation always wins over an
    /// R1-half one, and a centroid that joins never becomes a span (R-BIO-1 Q1).
    static func judge(targets: [Target], partners: [Target]?, group: [String: String], groupOrder: [String: Int],
                      settings: AmpliconProductEndSettings) -> Verdict {
        var joins: [AmpliconGroupCandidate] = [], halves: [AmpliconGroupCandidate] = []
        for (label, relation) in targets {
            guard let held = group[label] else { continue }
            let c = AmpliconProductEndRules.classify(relation, settings: settings)
            if c.same || c.dep {
                joins.append(AmpliconGroupCandidate(qf: c.qf, same: c.same, group: held, via: label, tf: c.tf))
            } else if AmpliconProductEndRules.r1HalfRelates(relation, settings: settings) {
                halves.append(AmpliconGroupCandidate(qf: c.qf, same: false, group: held, via: label, tf: c.tf))
            }
        }
        if !joins.isEmpty {
            let (top, tie) = AmpliconProductEndRules.pick(joins, margin: settings.tieMargin, order: groupOrder)
            return tie ? .tie(top) : .join(top, top.same ? "same" : "dep")
        }
        if !halves.isEmpty {
            let (top, tie) = AmpliconProductEndRules.pick(halves, margin: settings.tieMargin, order: groupOrder)
            if !tie { return .join(top, "half") }
        }
        let pool = partners ?? targets
        if settings.spanCoveredShare > 0, let first = pool.first,
           let span = AmpliconProductEndRules.span(
               length: first.relation.length, spacer: first.relation.spacer,
               partners: pool.compactMap { target in group[target.label].map { ($0, target.relation) } }, settings: settings
           ) {
            return .span(cover: span.cover, start: span.start, end: span.end)
        }
        return .none
    }

    /// The chimeras (SEED-MIXED-BIN): joined centroids whose start half one whole centroid covers and whose end half
    /// another covers, each at least `chimeraHalfShare` of the half from its product end, the two whole centroids sharing
    /// no product end. Every centroid may be a partner, later ones included, so the verdict does not depend on which
    /// centroid the discovery sample made heavier. Returns each chimera with its cover and its two partners, the
    /// earliest in `order` first. With `partners`, only those centroids may cover a half (the pool rescue, R-BIO-6).
    static func chimeras(order: [String], info: Relations, settings: AmpliconProductEndSettings,
                         partners: Set<String>? = nil) -> [String: (cover: Double, start: String, end: String)] {
        let share = settings.chimeraHalfShare
        guard share > 0 else { return [:] }
        var position: [String: Int] = [:]
        for (index, label) in order.enumerated() { position[label] = index }
        var starts: [String: [(String, Int)]] = [:], ends: [String: [(String, Int)]] = [:]
        var span: [String: Int] = [:]
        for (key, r) in info where r.spacer > 0 && r.targetSpacer == 0 && position[key.query] != nil
            && position[key.target] != nil && partners.map({ $0.contains(key.target) }) ?? true {
            span[key.query] = r.length - r.spacer
            if r.startShared, r.startSegment > 0, Double(r.startStretch) >= share * Double(r.startSegment) {
                starts[key.query, default: []].append((key.target, r.startStretch))
            }
            if r.endShared, r.endSegment > 0, Double(r.endStretch) >= share * Double(r.endSegment) {
                ends[key.query, default: []].append((key.target, r.endStretch))
            }
        }
        var found: [String: (cover: Double, start: String, end: String)] = [:]
        for c in order {
            guard let s = starts[c]?.sorted(by: { position[$0.0]! < position[$1.0]! }),
                  let e = ends[c]?.sorted(by: { position[$0.0]! < position[$1.0]! }) else { continue }
            search: for (first, startStretch) in s {
                for (second, endStretch) in e where first != second
                    && info[AmpliconProductEndRules.PairKey(query: first, target: second)] == nil
                    && info[AmpliconProductEndRules.PairKey(query: second, target: first)] == nil {
                    let length = max(span[c] ?? 1, 1)
                    found[c] = (Double(min(length, startStretch + endStretch)) / Double(length), first, second)
                    break search
                }
            }
        }
        return found
    }

    /// Pass 1 (A3, with A4's R1-half fallback and span rule): each centroid against the earlier eligible ones only. A
    /// chimera is placed first and is never eligible.
    static func firstPass(order: [String], weights: [String: Int], units: [String: Int], info: Relations,
                          settings: AmpliconProductEndSettings) -> AmpliconCentroidGrouping {
        var position: [String: Int] = [:]
        for (index, label) in order.enumerated() { position[label] = index }
        let byCentroid = targetsByCentroid(info, position: position)
        let chimeric = chimeras(order: order, info: info, settings: settings)
        var group: [String: String] = [:]
        var eligible = Set<String>()
        var groupOrder: [String: Int] = [:]
        var places: [String: AmpliconCentroidPlace] = [:]
        for c in order {
            let targets = (byCentroid[c] ?? []).filter { position[$0.label]! < position[c]! && eligible.contains($0.label) }
            func place(_ g: String, _ relation: String, _ qf: Double, _ tf: Double, _ via: String) {
                group[c] = g
                places[c] = AmpliconCentroidPlace(group: g, relation: relation, qf: qf, tf: tf, via: via, eligible: false,
                                                  weight: weights[c] ?? 1, units: units[c] ?? 0)
            }
            if let chimera = chimeric[c] {
                place(c, "chimera", chimera.cover, 0, chimera.start + "+" + chimera.end)
                groupOrder[c] = position[c]
                continue
            }
            switch judge(targets: targets, partners: nil, group: group, groupOrder: groupOrder, settings: settings) {
            case .none:
                place(c, "root", 0, 0, "-")
                eligible.insert(c)
                groupOrder[c] = position[c]
            case .tie(let top):
                place(c, "span", top.qf, top.tf, top.via)
                groupOrder[c] = position[c]
            case .span(let cover, let start, let end):
                place(c, "span", cover, 0, start + "+" + end)
                groupOrder[c] = position[c]
            case .join(let top, let relation):
                place(top.group, relation, top.qf, top.tf, top.via)
                // A whole product that joined by its R1 half becomes a target itself.
                let whole = info[AmpliconProductEndRules.PairKey(query: c, target: top.via)]?.spacer == 0
                if relation == "same" || (relation == "half" && whole) { eligible.insert(c) }
            }
        }
        for c in eligible { places[c]?.eligible = true }
        return AmpliconCentroidGrouping(order: order, places: places)
    }

    /// Pass 2 (A4 change 4, the empty-root recheck): a root with no members is judged again against the eligible
    /// centroids of every other group, later ones included. A span found here may pair with span centroids and needs a
    /// partner group heavier, by summed `;size=`, than the root. Returns the centroids it moved.
    @discardableResult
    static func recheckEmptyRoots(_ grouping: inout AmpliconCentroidGrouping, info: Relations,
                                  settings: AmpliconProductEndSettings) -> Int {
        let order = grouping.order
        var position: [String: Int] = [:]
        for (index, label) in order.enumerated() { position[label] = index }
        let byCentroid = targetsByCentroid(info, position: position)
        let groupOrder = grouping.firstPassGroupOrder
        var group = grouping.places.mapValues(\.group)
        var relation = grouping.places.mapValues(\.relation)
        var eligible = Set(grouping.places.filter { $0.value.eligible }.map(\.key))
        let weight = grouping.places.mapValues(\.weight)
        var members: [String: [String]] = [:]
        for c in order { if let g = group[c] { members[g, default: []].append(c) } }
        var groupWeight: [String: Int] = [:]
        for c in order where relation[c] != "span" { if let g = group[c] { groupWeight[g, default: 0] += weight[c] ?? 1 } }
        var moved = 0
        for c in order {
            guard relation[c] == "root", (members[c]?.count ?? 0) <= 1 else { continue }
            let all = byCentroid[c] ?? []
            let targets = all.filter { eligible.contains($0.label) && group[$0.label] != c && relation[$0.label] != "span" }
            let partners = targets + all.filter { ["span", "span2"].contains(relation[$0.label]) && $0.label != c }
            switch judge(targets: targets, partners: partners, group: group, groupOrder: groupOrder, settings: settings) {
            case .join(let top, let kind):
                eligible.remove(c)
                members[c] = []
                group[c] = top.group
                relation[c] = kind + "2"
                members[top.group, default: []].append(c)
                groupWeight[top.group, default: 0] += weight[c] ?? 1
                grouping.places[c]?.group = top.group
                grouping.places[c]?.relation = kind + "2"
                grouping.places[c]?.qf = top.qf
                grouping.places[c]?.tf = top.tf
                grouping.places[c]?.via = top.via
                moved += 1
            case .span(let cover, let start, let end)
                where max(groupWeight[start] ?? 0, groupWeight[end] ?? 0) > (weight[c] ?? 1):
                eligible.remove(c)
                members[c] = []
                relation[c] = "span2"
                grouping.places[c]?.relation = "span2"
                grouping.places[c]?.qf = cover
                grouping.places[c]?.tf = 0
                grouping.places[c]?.via = start + "+" + end
                moved += 1
            default:
                break
            }
        }
        for c in order { grouping.places[c]?.eligible = eligible.contains(c) }
        return moved
    }

    /// The read passes of group_centroids_v3.py `reads`: a unit joins the group of a centroid it relates to by dep or
    /// same, or by one half of a joined unit covered `readHalfShare` from its product end. A tie goes to the larger
    /// group. Returns each placed unit with its group and the centroid it came through.
    static func placeUnits(info: Relations, groupOf: [String: String], groupOrder: [String: Int], sizes: [String: Int],
                           settings: AmpliconProductEndSettings) -> [(unit: String, group: String, via: String)] {
        var byUnit: [String: [(order: (Int, Int), candidate: AmpliconGroupCandidate)]] = [:]
        for (key, relation) in info {
            guard let group = groupOf[key.target] else { continue }
            let c = AmpliconProductEndRules.classify(relation, settings: settings, half: settings.readHalfShare)
            guard c.same || c.dep else { continue }
            byUnit[key.query, default: []].append(
                (relation.firstSeen, AmpliconGroupCandidate(qf: c.qf, same: c.same, group: group, via: key.target, tf: c.tf))
            )
        }
        var placed: [(unit: String, group: String, via: String)] = []
        for unit in byUnit.keys.sorted() {
            let candidates = byUnit[unit]!.sorted { $0.order < $1.order }.map(\.candidate)
            let (top, tie) = AmpliconProductEndRules.pick(candidates, margin: settings.tieMargin, order: groupOrder, sizes: sizes)
            if !tie { placed.append((unit, top.group, top.via)) }
        }
        return placed
    }

    /// Folds each centroid into its group's root, as the fold stage does, so every unit follows its centroid.
    static func apply(_ grouping: AmpliconCentroidGrouping, to state: inout AmpliconBinningState) {
        let index = AmpliconClustering.groupIndex(state)
        for label in grouping.order {
            guard let place = grouping.places[label], place.group != label, let from = index[label],
                  let to = index[place.group], from != to else { continue }
            state.foldedInto[from] = to
        }
        state.groupOfUnit = state.groupOfUnit.map { $0 < 0 ? $0 : AmpliconFoldStage.resolve($0, in: state.foldedInto) }
    }

    /// Units per centroid label, from the units' current groups.
    static func unitsPerCentroid(_ state: AmpliconBinningState) -> [String: Int] {
        var counts = [Int](repeating: 0, count: state.groupNames.count)
        for group in state.groupOfUnit where group >= 0 && Int(group) < counts.count { counts[Int(group)] += 1 }
        var units: [String: Int] = [:]
        for (index, name) in state.groupNames.enumerated() { units[name, default: 0] += counts[index] }
        return units
    }
}
