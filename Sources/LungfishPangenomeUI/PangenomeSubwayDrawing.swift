// SPDX-License-Identifier: MIT
import LungfishIO
import LungfishKit
import SwiftUI

/// Labels and hit targets use the same positions as the paths in the Canvas.
/// There is no inference from a crossing. Only a marked stop joins lines.
struct SubwayDrawing {
    struct Stop: Identifiable {
        let id: Int
        let column: Int
        let station: SubwayLayout.Station
        let point: CGPoint
        let size: CGFloat
        let label: String
        let next: Bool
    }

    struct Line {
        var points = [CGPoint]()
        var start: CGPoint?
        var end: CGPoint?
    }

    let lines: [Line]
    let stops: [Stop]
    let width: CGFloat
    let height: CGFloat
    let stride: CGFloat
    let layout: SubwayLayout

    init(_ graph: GFAGraph, routes: [SubwayRoutes.Route], available: CGFloat, scale: CGFloat) {
        let layout = SubwayLayout(routes)
        self.layout = layout
        let count = routes.count
        let maxRows = layout.columns.map { $0.stations.count + ($0.bypass.isEmpty ? 0 : 1) }.max() ?? 1
        let spacing = max(60 * scale, (available - 144 * scale) / CGFloat(max(1, layout.columns.count - 1)))
        let width = spacing * CGFloat(max(0, layout.columns.count - 1)) + 144 * scale
        let height = CGFloat(max(140, 46 + count * 28, 35 + 86 * maxRows)) * scale
        self.height = height
        self.width = width
        stride = spacing
        let baseline = maxRows > 1 ? 64 * scale : height / 2 + 6
        var lines = Array(repeating: Line(), count: count)
        var stops = [Stop]()
        for (column, group) in layout.columns.enumerated() {
            let x = scale * 72 + spacing * CGFloat(column)
            var row = 0
            for station in group.stations {
                let y = baseline + CGFloat(row) * 86 * scale
                let size = CGFloat(17 + (station.lanes.count - 1) * 6) * scale
                let isNext = station.lanes.contains { lane in group.ordinals[lane] == routes[lane].center + 1 }
                let label = Self.label(station.step, in: graph)
                stops.append(Stop(id: stops.count, column: column, station: station, point: CGPoint(x: x, y: y),
                                  size: size, label: label, next: isNext))
                for (offset, lane) in station.lanes.enumerated() {
                    let dy = (CGFloat(offset) - CGFloat(station.lanes.count - 1) / 2) * 6 * scale
                    lines[lane].points.append(CGPoint(x: x, y: y + dy))
                }
                row += 1
            }
            for (offset, lane) in group.bypass.enumerated() {
                let dy = (CGFloat(offset) - CGFloat(group.bypass.count - 1) / 2) * 6 * scale
                lines[lane].points.append(CGPoint(x: x, y: baseline + CGFloat(row) * 86 * scale + dy))
            }
        }
        // A clipped line starts or stops at its actual first/last shown station.
        for i in routes.indices {
            let y = height / 2 + (CGFloat(i) - CGFloat(count - 1) / 2) * 28 * scale
            if layout.columns.first?.ordinals[i] != nil {
                let p = CGPoint(x: 14 * scale, y: y)
                lines[i].start = p
                lines[i].points.insert(p, at: 0)
            }
            if layout.columns.last?.ordinals[i] != nil {
                let p = CGPoint(x: width - 14 * scale, y: y)
                lines[i].end = p
                lines[i].points.append(p)
            }
        }
        self.lines = lines
        self.stops = stops
    }

    static func label(_ step: GFAStep, in graph: GFAGraph) -> String {
        guard let length = graph.segment(step.id)?.length else { return step.label }
        if length <= 6, let sequence = try? graph.sequence(for: step) { return sequence }
        return length.formatted() + " bp"
    }

    static func color(_ index: Int) -> Color {
        let palette: [Color] = [.blue, .orange, .purple, .teal, .pink, .indigo]
        return palette[index % palette.count]
    }

    /// Round the corners around a short horizontal landing at each station.
    static func track(_ points: [CGPoint], scale: CGFloat) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for (a, b) in zip(points, points.dropFirst()) {
            let middle = (a.x + b.x) / 2
            let run = min(abs(a.y - b.y) / 2, (b.x - a.x) * 0.32)
            if run < 1 {
                path.addLine(to: b)
            } else {
                path.addArc(tangent1End: CGPoint(x: middle - run, y: a.y),
                            tangent2End: CGPoint(x: middle + run, y: b.y), radius: min(run, 11 * scale))
                path.addArc(tangent1End: CGPoint(x: middle + run, y: b.y),
                            tangent2End: b, radius: min(run, 11 * scale))
                path.addLine(to: b)
            }
        }
        return path
    }
}

@MainActor
struct SubwayDiagram: View {
    let graph: GFAGraph
    let snapshot: PangenomeGraphSnapshot
    let routes: [SubwayRoutes.Route]
    let width: CGFloat
    @Binding var trace: Int?
    @Binding var selection: PanSelection
    @State private var over: Int?
    private var scale: CGFloat { max(1, ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: 12) / 12) }

    var body: some View {
        let map = SubwayDrawing(graph, routes: routes, available: width, scale: scale)
        return ScrollViewReader { reader in
            ScrollView(.horizontal) {
                ZStack(alignment: .topLeading) {
                    tracks(map)
                    ForEach(map.stops) { stop in
                        station(stop, map: map)
                            .position(stop.point)
                            .id(stop.id)
                    }
                    ForEach(routes.indices, id: \.self) { i in
                        if let start = map.lines[i].start { badge(i).position(start) }
                        if let end = map.lines[i].end { badge(i).position(end) }
                    }
                }
                .frame(width: map.width, height: map.height)
            }
            .frame(height: map.height + 5)
            .onAppear { center(reader, map) }
            .onChange(of: snapshot.focus) { center(reader, map) }
            .onChange(of: width) { center(reader, map) }
        }
    }

    private func center(_ reader: ScrollViewProxy, _ map: SubwayDrawing) {
        if map.width > width, let id = map.stops.first(where: { $0.column == map.layout.center })?.id {
            reader.scrollTo(id, anchor: .center)
        }
    }

    private func emphasized(_ lane: Int) -> Bool {
        if let highlighted = over ?? trace { return lane == highlighted }
        if let branch = snapshot.key.branch { return routes[lane].nextStep == branch }
        return true
    }

    private func tracks(_ map: SubwayDrawing) -> some View {
        Canvas { context, _ in
            for foreground in [false, true] {
                for (i, line) in map.lines.enumerated() where emphasized(i) == foreground {
                    let path = SubwayDrawing.track(line.points, scale: scale)
                    let style = StrokeStyle(lineWidth: 4.3 * scale, lineCap: .round, lineJoin: .round)
                    context.stroke(path, with: .color(Color(nsColor: .textBackgroundColor)), lineWidth: 5.7 * scale)
                    context.stroke(path, with: .color(SubwayDrawing.color(i).opacity(foreground ? 1 : 0.21)), style: style)
                }
            }
        }.frame(width: map.width, height: map.height).accessibilityHidden(true)
    }

    private func badge(_ i: Int) -> some View {
        Button {
            trace = trace == i ? nil : i
        } label: {
            Text("\(i + 1)").font(.callout.weight(.bold)).monospacedDigit()
                .frame(width: 21 * scale, height: 21 * scale)
                .background(Color(nsColor: .textBackgroundColor), in: Circle())
                .overlay(Circle().stroke(SubwayDrawing.color(i), lineWidth: 2.7))
                .opacity(emphasized(i) ? 1 : 0.48)
        }
        .buttonStyle(.plain)
        .onHover { over = $0 ? i : nil }
        .accessibilityLabel("Trace line \(i + 1), \(routes[i].count) visits")
        .help("Highlight line \(i + 1) through every shared segment")
    }

    private func station(_ stop: SubwayDrawing.Stop, map: SubwayDrawing) -> some View {
        let here = stop.column == map.layout.center
        let lanes = stop.station.lanes
        let step = stop.station.step
        let next = trace.flatMap { lane in
            lanes.contains(lane) ? map.layout.columns[stop.column].ordinals[lane] == routes[lane].center + 1 : nil
        } ?? stop.next
        let active = next && snapshot.key.branch == step
        let selected = here || active
        let tint: Color = selected ? .accentColor : .primary
        let lane = trace.flatMap { lanes.contains($0) ? $0 : nil } ?? lanes[0]
        let caption = (here ? "Current segment" : next ? "Select next sequence" : "Go to segment") +
            " " + step.label + ", " + stop.label + " · lines " + lanes.map { String($0 + 1) }.joined(separator: ", ")
        return Button {
            if next {
                var target = snapshot.key
                target.branch = active ? nil : step
                if graph.accepts(target) { selection = target; trace = nil }
            } else if here {
                var target = snapshot.key
                target.branch = nil
                selection = target
                trace = nil
            } else if let i = map.layout.columns[stop.column].ordinals[lane] {
                selection = routes[lane].target(at: i)
                trace = nil
            }
        } label: {
            Capsule()
                .fill(Color(nsColor: .textBackgroundColor))
                .overlay(Capsule().stroke(tint, lineWidth: selected ? 3 : 1.8))
                .overlay {
                    if selected {
                        Image(systemName: active ? "checkmark" : "circle.fill")
                            .font(.system(size: 9 * scale, weight: .bold)).foregroundStyle(tint)
                    }
                }
                .frame(width: 16 * scale, height: stop.size)
                .frame(width: 32 * scale, height: max(30 * scale, stop.size))
                .overlay {
                    Text(verbatim: stop.label)
                        .font(.callout.monospaced().weight(selected || next ? .bold : .regular))
                        .foregroundStyle(tint).lineLimit(1).truncationMode(.middle)
                        .frame(width: min(130 * scale, map.stride - 4))
                        .offset(y: -stop.size / 2 - 14 * scale)
                }
                .overlay {
                    if here {
                        Text("Here").font(.callout.weight(.semibold)).foregroundStyle(Color.accentColor)
                            .fixedSize().offset(y: stop.size / 2 + 13 * scale)
                    } else if !lanes.contains(0), lanes.count <= 3 {
                        Text(verbatim: lanes.map { String($0 + 1) }.joined(separator: " · "))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .fixedSize().offset(y: stop.size / 2 + 12 * scale)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(caption)
        .accessibilityLabel(caption)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
