// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

/// A catalogue row groups identical oriented stops around one occurrence.
/// A path may visit the same segment more than once, even on different routes.
struct PangenomeSubwayTable: View {
    private let catalogue: RouteCatalogue?
    private let key: PanSelection
    @Binding private var selection: PanSelection

    init(graph: GFAGraph, snapshot: PangenomeGraphSnapshot, selection: Binding<PanSelection>) {
        key = snapshot.key
        catalogue = snapshot.subway.map { RouteCatalogue(graph, $0) }
        _selection = selection
    }

    var body: some View {
        if let catalogue, !catalogue.rows.isEmpty {
            SubwayCatalogueView(routes: catalogue, key: key, selection: $selection)
        } else {
            ContentUnavailableView(
                catalogue?.visits == 0 ? "No recorded visits" : "Too many visits to group here",
                systemImage: "tablecells",
                description: Text("Open Graph details to explore the surrounding links.")
            )
        }
    }
}

private typealias RecordedRoute = SubwayRoutes.Route

/// Compare positions in step order, without aligning bases or inferring
/// differences at fragment boundaries. Exclude the shared focal step.
struct SubwayStepComparison: Equatable {
    let compared: Int
    let changed: Int

    init(_ route: SubwayRoutes.Route, against baseline: SubwayRoutes.Route) {
        var available = 0, different = 0
        for index in route.steps.indices where index != route.center {
            let corresponding = baseline.center + (index - route.center)
            guard baseline.steps.indices.contains(corresponding) else { continue }
            available += 1
            if baseline.steps[corresponding] != route.steps[index] { different += 1 }
        }
        compared = available
        changed = different
    }
}

private enum RouteFilter: Hashable {
    case all
    case branch(GFAStep)
    case boundary

    func matches(_ route: RecordedRoute) -> Bool {
        switch self {
        case .all: true
        case .branch(let step): route.nextStep == step
        case .boundary: route.nextStep == nil
        }
    }
}

private struct CatalogueRow: Identifiable {
    let id: Int
    let route: RecordedRoute
    let name: String
    let fullName: String
    let next: String
    let references: String
    let difference: SubwayStepComparison?
    var visits: Int { route.count }
    var copies: Int { route.haplotypeCount }
    var changed: Int {
        guard let difference, difference.compared > 0 else { return -1 }
        return difference.changed
    }

    init(index: Int, route: RecordedRoute, graph: GFAGraph, labels: [GFAStep: String], baseline: RecordedRoute?) {
        self.id = index
        self.route = route
        name = graph.paths[route.pathIndex].comparisonLabel
        fullName = graph.paths[route.pathIndex].id
        next = route.nextStep.flatMap { labels[$0] } ?? route.right.rawValue
        references = route.referenceNames.map { name in
            name + " ×" + route.referenceVisits[name, default: 0].formatted()
        }.joined(separator: ", ")
        difference = baseline.map { SubwayStepComparison(route, against: $0) }
    }
}

/// Only pass the small group summaries and distinct labels into the table.
/// In particular, no per-cell view retains the graph's visit indexes.
private struct RouteCatalogue {
    let rows: [CatalogueRow]
    let labels: [GFAStep: String]
    let baseline: RecordedRoute?
    let branches: [GFAStep]
    let hasBoundary: Bool
    let visits: Int
    let uncataloguedVisits: Int

    init(_ graph: GFAGraph, _ routes: SubwayRoutes) {
        visits = routes.visits
        uncataloguedVisits = routes.uncataloguedVisits
        let baseline = routes.catalog.first(where: \.followed)
        self.baseline = baseline
        var labels = [GFAStep: String]()
        for route in routes.catalog {
            for step in route.steps where labels[step] == nil {
                labels[step] = SubwayDrawing.label(step, in: graph)
            }
        }
        self.labels = labels
        branches = Set(routes.catalog.compactMap(\.nextStep)).sorted { $0.label < $1.label }
        hasBoundary = routes.catalog.contains { $0.nextStep == nil }
        rows = routes.catalog.enumerated().map {
            CatalogueRow(index: $0.offset, route: $0.element, graph: graph, labels: labels, baseline: baseline)
        }
    }
}

private struct SubwayCatalogueView: View {
    let routes: RouteCatalogue
    let key: PanSelection
    @Binding var selection: PanSelection
    private var selectedBranch: GFAStep? { key.branch }

    // Preserve AppKit's table and column views when the locus changes.
    // Scope interactions to the current selection so old filters cannot
    // briefly hide the first set of results at the new position.
    private struct Options {
        let key: PanSelection
        var filter = RouteFilter.all
        var sort = [KeyPathComparator(\CatalogueRow.visits, order: .reverse)]
        var highlighted: Int?
    }

    @State private var stored: Options?
    private var options: Options {
        get {
            if let stored, stored.key == key { return stored }
            return Options(key: key)
        }
        nonmutating set { stored = newValue }
    }

    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }

    var body: some View {
        let baseline = routes.baseline
        let current = options
        let rows = routes.rows.filter { current.filter.matches($0.route) }.sorted(using: current.sort)
        let active = rows.first { $0.id == current.highlighted } ?? rows.first(where: { $0.route.followed }) ?? rows.first
        GeometryReader { geometry in
            let wide = geometry.size.width >= ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: 770)
            VStack(alignment: .leading, spacing: 0) {
                header(rows)
                Divider()
                // Reuse the table across loci. Reset its row model on branch
                // changes to avoid reentrant AppKit selection while unfiltering.
                routeTable(rows, active: active, wide: wide, baseline: baseline)
                    .id(current.filter)
                if let active {
                    Divider()
                    comparison(active, baseline: baseline)
                }
            }
        }
        .onChange(of: key) { stored = nil }
    }

    private func header(_ rows: [CatalogueRow]) -> some View {
        let filter = Binding(get: { options.filter }, set: { value in
            var updated = options
            updated.filter = value
            updated.highlighted = nil
            options = updated
        })
        let total = rows.reduce(0) { $0 + $1.visits }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Picker("Branch", selection: filter) {
                    Text("All routes").tag(RouteFilter.all)
                    ForEach(routes.branches, id: \.self) { step in
                        let suffix = step == selectedBranch ? " · Selected" : ""
                        Text(verbatim: (routes.labels[step] ?? step.label) + " · " + step.label + suffix)
                            .tag(RouteFilter.branch(step))
                    }
                    if routes.hasBoundary { Text("No next stop").tag(RouteFilter.boundary) }
                }
                .controlSize(.small).frame(maxWidth: 255)
                .help("Filter on the next segment in the direction shown. This changes only this table.")
                Spacer(minLength: 0)
                Text(verbatim: (rows.count == 1 ? "1 route" : rows.count.formatted() + " routes")
                     + " · " + total.formatted() + " of " + routes.visits.formatted()
                     + (routes.visits == 1 ? " visit" : " visits"))
                    .monospacedDigit().font(heading)
                    .help("Each pass through the selected segment counts once. One path can pass through it more than once.")
            }
            if routes.uncataloguedVisits > 0 {
                Text(routes.uncataloguedVisits == 1
                     ? "Grouping limit · 1 visit omitted"
                     : "Grouping limit · \(routes.uncataloguedVisits) visits omitted")
                    .font(detail).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func routeTable(_ rows: [CatalogueRow], active: CatalogueRow?, wide: Bool,
                            baseline: RecordedRoute?) -> some View {
        let order = Binding(get: { options.sort }, set: { options.sort = $0 })
        return Table(rows, selection: Binding(get: { active?.id }, set: { options.highlighted = $0 }), sortOrder: order) {
            TableColumn("Next", value: \.next) { row in
                HStack(spacing: 5) {
                    if let line = row.route.displayLine {
                        Text("L\(line)").fontWeight(.semibold)
                            .accessibilityLabel("Subway line \(line)")
                    }
                    if let selectedBranch, selectedBranch == row.route.nextStep {
                        Image(systemName: "checkmark").accessibilityLabel("Selected branch")
                    }
                    Text(verbatim: row.next).monospaced()
                }
                .lineLimit(1).help(row.route.nextStep?.label ?? row.route.right.rawValue)
            }.width(min: 60, ideal: 90, max: 155)
            TableColumn("Example path", value: \.name) { row in
                HStack(spacing: 4) {
                    if row.route.followed { Image(systemName: "pin.fill").accessibilityLabel("Following") }
                    Text(verbatim: row.name).lineLimit(1).truncationMode(.middle)
                }.help(row.fullName)
            }.width(min: 95, ideal: 160)
            if let baseline {
                TableColumn("Steps vs followed") { row in
                    RoutePattern(labels: routes.labels, route: row.route, baseline: baseline)
                }.width(min: 182, ideal: 195, max: 208)
            }
            TableColumn("Visits", value: \.visits) { row in
                Text(row.visits.formatted()).monospacedDigit()
            }.width(min: 58, ideal: 72, max: 100)
            TableColumn("Haplotypes", value: \.copies) { row in
                Text(row.copies.formatted()).monospacedDigit()
            }.width(min: 83, ideal: 104, max: 140)
            if wide {
                TableColumn("Reference visits", value: \.references) { row in
                    Text(verbatim: row.references.isEmpty ? "—" : row.references)
                        .lineLimit(1).help(row.references)
                }.width(min: 122, ideal: 175)
                TableColumn("Stops differing", value: \.changed) { row in
                    difference(row)
                }.width(min: 105, ideal: 122, max: 168)
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: true))
        .font(ContentTypographyModel.shared.font(for: .body))
    }

    @ViewBuilder
    private func difference(_ row: CatalogueRow) -> some View {
        if row.route.followed {
            Text("Following").foregroundStyle(.secondary)
        } else if let value = row.difference, value.compared > 0 {
            Text("\(value.changed) of \(value.compared)").monospacedDigit()
                .help("Different oriented segments at matching step offsets from the focus")
        } else {
            Text("—").accessibilityLabel("No comparable steps")
        }
    }

    private func comparison(_ row: CatalogueRow, baseline: RecordedRoute?) -> some View {
        let route = row.route
        let other = route.followed ? nil : baseline
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(verbatim: row.name).font(heading).lineLimit(1).truncationMode(.middle)
                    .help(row.fullName)
                if route.reverse { Text("Reverse").foregroundStyle(.secondary).help("Example read in reverse") }
                Spacer(minLength: 2)
                if route.followed {
                    Label("Following", systemImage: "pin.fill")
                } else {
                    Button("Follow example") { selection = route.target(at: route.center) }
                        .controlSize(.small).help("Trace the example path at this exact visit in the subway map.")
                }
            }
            HStack(spacing: 10) {
                if route.oppositeVisits > 0 {
                    Text("\(route.oppositeVisits) read in reverse").help("Visits normalized to the displayed direction")
                }
                if !row.references.isEmpty {
                    Text(verbatim: "Reference visits · " + row.references).lineLimit(1)
                        .help(row.references)
                }
                if route.repeatedRecordVisits > 0 {
                    Text("Repeated visits · \(route.repeatedRecordVisits)").monospacedDigit()
                        .help("Extra visits by the same record on this route, counted after its first visit.")
                }
            }.foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.followed ? "Following" : "Example")
                    if other != nil { Text("Following") }
                }
                .fixedSize()
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 2) {
                        stopRow(route, compare: other)
                        if let other { stopRow(other, compare: nil) }
                    }
                }
                .defaultScrollAnchor(.center, for: .initialOffset)
                .defaultScrollAnchor(.leading, for: .alignment)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let value = row.difference, other != nil, value.compared > 0 {
                Text("\(value.changed) of \(value.compared) stops differ")
                    .foregroundStyle(.secondary)
                    .help("Underlines mark different segments or directions at matching step offsets. Bases are unaligned.")
            } else if other != nil {
                Text("No comparable steps").foregroundStyle(.secondary)
                    .help("The routes share no neighboring step offsets. Dashes indicate unavailable steps.")
            }
        }
        .font(detail).padding(.horizontal, 14).padding(.vertical, 8)
    }

    private func stopRow(_ route: RecordedRoute, compare: RecordedRoute?) -> some View {
        HStack(spacing: 4) {
            ForEach(-5...5, id: \.self) { offset in
                stop(route, offset: offset, compare: compare)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(width: ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: 60))
            }
        }
    }

    @ViewBuilder private func stop(_ route: RecordedRoute, offset: Int, compare: RecordedRoute?) -> some View {
        let index = route.center + offset
        if route.steps.indices.contains(index) {
            let step = route.steps[index]
            let name = routes.labels[step] ?? step.label
            let changed = compare.map {
                let corresponding = $0.center + offset
                return $0.steps.indices.contains(corresponding) && $0.steps[corresponding] != step
            } ?? false
            let focus = offset == 0
            let title = focus ? "[" + name + "]" : name
            let prefix = focus ? "Focused segment " : "Segment "
            let note = changed ? ", differs from followed path" : ""
            let description = prefix + step.label + ", " + name + note
            Text(verbatim: title)
                .monospaced().fontWeight(changed || focus ? .bold : .regular)
                .underline(changed)
                .foregroundStyle(focus ? Color.accentColor : Color.primary)
                .help(description)
                .accessibilityLabel(description)
        } else {
            let boundary = offset < 0 ? route.left : route.right
            Text("—").foregroundStyle(.secondary).help(boundary.rawValue)
                .accessibilityLabel(boundary.rawValue)
        }
    }
}


/// One drawing per visible row. The same glyphs drive tooltips and VoiceOver.
/// A different segment with the same spelling is still a different stop.
private struct RoutePattern: View {
    private struct Glyph {
        let symbol: String
        let description: String
        let different: Bool
    }

    private let glyphs: [Glyph]
    @State private var hovered: Int?

    init(labels: [GFAStep: String], route: RecordedRoute, baseline: RecordedRoute) {
        glyphs = (-5...5).map { offset in
            Self.glyph(offset, route, baseline, labels)
        }
    }

    var body: some View {
        let font = ContentTypographyModel.shared.font(for: .detail).monospaced()
        let height = max(16, ContentTypographyModel.shared.resolvedNSFont(for: .detail).pointSize + 4)
        GeometryReader { proxy in
            Canvas { context, size in
                let width = size.width / 11
                for (index, glyph) in glyphs.enumerated() {
                    let frame = CGRect(x: CGFloat(index) * width, y: 0, width: max(1, width - 1), height: size.height)
                    if index == 5 || glyph.different {
                        let fill = index == 5 ? Color.secondary.opacity(0.2) : Color.accentColor.opacity(0.17)
                        context.fill(Path(roundedRect: frame, cornerRadius: 2), with: .color(fill))
                    }
                    let weight: Font.Weight = index == 5 || glyph.different ? .bold : .regular
                    context.draw(Text(verbatim: glyph.symbol).font(font.weight(weight)),
                                 at: CGPoint(x: frame.midX, y: frame.midY))
                }
            }
            .onContinuousHover { phase in
                if case .active(let point) = phase, proxy.size.width > 0, point.x.isFinite {
                    let fraction = min(1, max(0, point.x / proxy.size.width))
                    let index = min(10, Int(fraction * 11))
                    if hovered != index { hovered = index }
                } else if hovered != nil {
                    hovered = nil
                }
            }
            .help(hovered.map { glyphs[$0].description } ?? "Steps compared with the followed path")
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(glyphs.map(\.description).joined(separator: ", "))
    }

    private static func glyph(_ offset: Int, _ route: RecordedRoute, _ baseline: RecordedRoute,
                              _ labels: [GFAStep: String]) -> Glyph {
        let i = route.center + offset
        let j = baseline.center + offset
        let step = route.steps.indices.contains(i) ? route.steps[i] : nil
        let ref = baseline.steps.indices.contains(j) ? baseline.steps[j] : nil
        let label = step.flatMap { labels[$0] }
        let different = step != nil && ref != nil && step != ref
        let symbol: String
        if step == nil || ref == nil { symbol = "–" }
        else if !route.followed && !different && offset != 0 { symbol = "·" }
        else if let label, label.count == 1 { symbol = label }
        else { symbol = different ? "≠" : "▪" }
        let location = offset == 0 ? "Focus" : "Step " + String(offset)
        let comparison = ref == nil ? " · no comparison" : different ? " · different" : step == nil ? "" : " · same"
        let summary = location + " · " + (label ?? "Unavailable") + comparison
        return Glyph(symbol: symbol, description: summary, different: different)
    }
}
