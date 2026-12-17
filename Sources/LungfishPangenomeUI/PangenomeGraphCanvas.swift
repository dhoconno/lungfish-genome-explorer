// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

/// One shared visit column. Leading or trailing blanks keep a record boundary
/// from shifting its focus relative to the other rows. Width includes the two
/// continuation marks, the row label, scroll indicator and both outer margins.
struct PanGraphRibbon {
    let labelWidth: CGFloat
    let cellWidth: CGFloat
    let gap: CGFloat
    let columns: Int
    let focusColumn: Int

    init(width: CGFloat, longIDs: Bool, preceding: Int, following: Int) {
        let compact = width < 540
        labelWidth = compact ? 96 : 124
        cellWidth = longIDs ? (compact ? 84 : 96) : 52
        gap = compact ? 8 : 14
        let available = width - 32 - 24 - 16 - labelWidth
        columns = min(15, max(1, Int((available + gap) / (cellWidth + gap))))
        let preferred = (columns - 1) / 2
        let before = min(preceding, max(preferred, columns - 1 - following))
        focusColumn = min(before, columns - 1)
    }

    func ordinals(count: Int, center: Int, reverse: Bool) -> [Int?] {
        (0..<columns).map { column in
            let offset = column - focusColumn
            let ordinal = center + (reverse ? -offset : offset)
            return (0..<count).contains(ordinal) ? ordinal : nil
        }
    }
}

@MainActor
struct PangenomeGraphCanvas: View {
    let graph: GFAGraph
    let snapshot: PangenomeGraphSnapshot
    @Binding var selection: PanSelection
    @State private var jumpTo = ""
    @State private var comparing = false
    @State private var expandedRows = false
    @State private var invalidStep = false
    @State private var baseMode = false
    @State private var overlaps = [GFAOccurrence]()

    // The first rows already prioritize different continuations. Keep those
    // visible by default while allowing more examples without resampling.
    private var compactCount: Int {
        guard graph.paths.first?.gbzOrigin != nil else { return snapshot.comparisons.count }
        return min(snapshot.comparisons.count, min(6, max(3, snapshot.outgoing.count)))
    }
    private var displayedRows: ArraySlice<Int> {
        snapshot.comparisons.prefix(expandedRows ? snapshot.comparisons.count : compactCount)
    }
    private var focus: GFAStep { snapshot.focus }
    private var path: GFAPath? { snapshot.key.pathIndex.map { graph.paths[$0] } }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Local graph", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.headline)
                        Spacer()
                        Text("+ forward  ·  − reverse").foregroundStyle(.secondary).font(.callout)
                    }
                    Text(guidance)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    PangenomeGraphFan(graph: graph, snapshot: snapshot, selection: $selection)
                    if let target = snapshot.key.branch {
                        HStack {
                            Text("Branch").foregroundStyle(.secondary)
                            Text(verbatim: focus.label + " → " + target.label)
                                .font(.body.monospaced().weight(.semibold)).lineLimit(1)
                            Spacer()
                            Button("Clear Branch") { selection.branch = nil }
                        }
                    }
                    if snapshot.key.pathIndex != nil && snapshot.comparisons.count > 1 {
                        comparison
                    }
                    if !graph.paths.isEmpty {
                        Divider()
                        HStack {
                            Label(graph.paths.first?.gbzOrigin == nil ? "Recorded paths and walks" : "Walks in this direction",
                                  systemImage: "rectangle.stack")
                                .font(.headline)
                            Spacer()
                            if compactCount < snapshot.comparisons.count {
                                Button(expandedRows ? "Show fewer" : "Show \(snapshot.comparisons.count) examples") {
                                    expandedRows.toggle()
                                }.controlSize(.small)
                            }
                            Text("Showing \(displayedRows.count) of \(snapshot.recordedHere) here")
                                .foregroundStyle(.secondary).font(.callout)
                        }
                        if let path, let step = snapshot.key.stepIndex, let anchor = snapshot.key.pathIndex {
                            anchorBar(path: path, step: step, anchor: anchor, width: geometry.size.width)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 14) {
                                Label("Following", systemImage: "pin.fill")
                                Label("Selected visit", systemImage: "square.inset.filled")
                                    .foregroundStyle(Color.accentColor)
                                Label(snapshot.key.branch == nil ? "Same segment and direction" : "Branch match",
                                      systemImage: "square")
                            }
                            Text("Select a step to follow its path. Repeated IDs are separate visits. Spacing shows step order only.")
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }.font(.caption)
                        let layout = ribbonLayout(width: geometry.size.width)
                        VStack(spacing: 0) {
                            ForEach(displayedRows, id: \.self) { index in
                                ribbon(index, layout: layout)
                                Divider()
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
        .onChange(of: snapshot.key) {
            invalidStep = false
            jumpTo = ""
            overlaps = []
            if (path?.length ?? 0) < 1 { baseMode = false }
        }
    }

    private var guidance: String {
        if graph.paths.isEmpty {
            return "Select a neighbor to move. Links show possible connections. No path records were supplied."
        }
        if let branch = snapshot.key.branch {
            guard snapshot.outgoing.contains(where: { $0.endpoint == branch && !$0.jump }) else {
                return "See Selected Item for records and samples on the selected branch."
            }
            if graph.paths.first?.gbzOrigin != nil {
                let visits = snapshot.branchVisits[branch, default: 0]
                return visits.formatted() + (visits == 1 ? " visit" : " visits")
                    + " in both directions combined, including references and repeats. See Selected Item for distinct labels."
            }
            let count = snapshot.branchRecords[branch, default: 0]
            return "\(count.formatted()) " + (count == 1 ? "record goes" : "records go")
                + " directly from " + focus.label + " to " + branch.label
                + " in this direction. See Selected Item for samples."
        }
        if graph.paths.first?.gbzOrigin != nil {
            if snapshot.outgoing.isEmpty { return "No next step is visible here. A walk may continue outside the loaded region." }
            return "Thicker outgoing lines mean more visits. Counts include both directions, references and repeated passes."
        }
        if snapshot.outgoing.allSatisfy(\.jump) {
            return "No outgoing links here. Select a step below to explore a different segment."
        }
        return "Choose an outgoing branch to compare records. Links show possible routes. Counts show records that follow each route."
    }

    private var anchorHasNext: Bool {
        guard let path, let i = snapshot.key.stepIndex else { return false }
        let j = i + (snapshot.key.reverse ? -1 : 1)
        return path.steps.indices.contains(j) && !path.jumpAfter.contains(min(i, j))
    }

    private var comparison: some View {
        DisclosureGroup("Compare alternatives", isExpanded: $comparing) {
            if comparing {
                let alternatives = snapshot.alternatives(in: graph)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Shown visits with a different next step. Compare up to 64 steps, stopping at gaps. Length excludes both flanks.")
                        .font(.caption).foregroundStyle(.secondary)
                    if alternatives.isEmpty {
                        Text(anchorHasNext ? "No alternate next step at these visits. Select a step before a split."
                             : "The anchor has no next step to compare before a gap or the end.")
                    }
                    ForEach(alternatives) { item in
                        let path = graph.paths[item.id]
                        let join = item.rejoin.map { " · rejoin " + $0.label } ?? ""
                        VStack(alignment: .leading, spacing: 2) {
                            Button {
                                select(item.id, item.start)
                            } label: {
                                Text(verbatim: path.comparisonLabel + " · step " + String(item.start + 1)
                                     + " · via " + item.via.label + join)
                            }
                            .buttonStyle(.link).help("Pin this visit on " + path.id)
                            Text(verbatim: item.explanation).font(.callout).monospacedDigit()
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            }
        }
    }

    private func anchorBar(path: GFAPath, step: Int, anchor: Int, width: CGFloat) -> some View {
        let delta = selection.reverse ? -1 : 1
        let layout = width < 590 ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading) {
            layout {
                HStack(spacing: 8) {
                    Button("Previous step", systemImage: "chevron.left") { select(anchor, step - delta) }
                        .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                        .help("Previous displayed step (⌥⌘←)")
                        .disabled(!path.steps.indices.contains(step - delta))
                    Text("Step \(step + 1) of \(path.steps.count)").monospacedDigit()
                    Button("Next step", systemImage: "chevron.right") { select(anchor, step + delta) }
                        .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                        .help("Next displayed step (⌥⌘→)")
                        .disabled(!path.steps.indices.contains(step + delta))
                }
                HStack(spacing: 8) {
                    if (path.length ?? 0) > 0 {
                        Picker("Go to", selection: $baseMode) {
                            Text("Step").tag(false)
                            Text(path.origin == nil ? "Local base" : "Position").tag(true)
                        }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 143)
                        .onChange(of: baseMode) { invalidStep = false; overlaps = [] }
                        .help("Position includes the recorded walk start. Local base starts at 1.")
                    }
                    TextField(baseMode ? (path.origin == nil ? "Local base" : "Position") : "Go to step", text: $jumpTo)
                        .frame(width: 95)
                        .onSubmit { jump(path: path, index: anchor) }
                        .onChange(of: jumpTo) { invalidStep = false; overlaps = [] }
                }
            }.labelStyle(.iconOnly)
            if invalidStep {
                Text(baseMode ? path.positionHint
                              : "Enter a step from 1 to \(path.steps.count).")
            }
            if !overlaps.isEmpty {
                HStack {
                    Text(overlaps.count > 50 ? "Overlapping visits · first 50" : "Overlapping visits")
                    Menu("Choose Step") {
                        ForEach(overlaps.prefix(50), id: \.self) { hit in
                            Button("Step \(hit.stepIndex + 1) · \(path.steps[hit.stepIndex].label)") {
                                select(anchor, hit.stepIndex)
                                overlaps = []
                            }
                        }
                    }.fixedSize()
                }
            }
        }
    }

    private func jump(path: GFAPath, index: Int) {
        guard let ordinal = GraphLocus.number(jumpTo) else {
            invalidStep = true
            return
        }
        if baseMode {
            let start = path.origin ?? 0
            guard ordinal > start else { invalidStep = true; return }
            let local = ordinal - start
            let hits = graph.occurrences(pathIndex: index, in: (local - 1)..<local, limit: 51)
            guard let first = hits.first else { invalidStep = true; return }
            if hits.count > 1 {
                overlaps = hits
            } else {
                select(index, first.stepIndex)
            }
        } else if ordinal <= path.steps.count {
            select(index, Int(ordinal) - 1)
        } else {
            invalidStep = true
        }
    }

    private func ribbonLayout(width: CGFloat) -> PanGraphRibbon {
        var longIDs = false
        var preceding = 0
        var following = 0
        for index in snapshot.comparisons {
            let center = snapshot.centers[index] ?? 0
            let steps = graph.paths[index].steps
            // Only inspect the 15 steps on either side that can fit on screen.
            let end = min(steps.count, center + 15)
            longIDs = longIDs || steps[max(0, center - 14)..<end].contains { $0.id.utf8.count > 4 }
            if snapshot.key.pathIndex == nil || snapshot.key.pathIndex == index || snapshot.key.branch != nil {
                preceding = max(preceding, center)
                following = max(following, steps.count - 1 - center)
            }
        }
        return PanGraphRibbon(width: width, longIDs: longIDs, preceding: selection.reverse ? following : preceding,
                              following: selection.reverse ? preceding : following)
    }

    private func ribbon(_ index: Int, layout: PanGraphRibbon) -> some View {
        let path = graph.paths[index]
        let anchor = index == snapshot.key.pathIndex
        let center = snapshot.centers[index] ?? 0
        let indices = layout.ordinals(count: path.steps.count, center: center, reverse: selection.reverse)
        let first = selection.reverse ? path.steps.count - 1 : 0
        let last = selection.reverse ? 0 : path.steps.count - 1
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if anchor { Image(systemName: "pin.fill").accessibilityLabel("Anchor") }
                    Text(verbatim: path.comparisonLabel).lineLimit(1).truncationMode(.middle)
                        .fontWeight(anchor ? .semibold : .regular).help(path.id)
                }
                Text(verbatim: path.steps.isEmpty ? "No steps" : "Step \(center + 1) · " + path.comparisonDetail)
                    .lineLimit(1).truncationMode(.tail).help(path.comparisonDetail)
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(width: layout.labelWidth, alignment: .leading)
            Text(path.steps.isEmpty || indices.contains(first) ? "" : "…").frame(width: 12)
            ForEach(indices.indices, id: \.self) { column in
                if let ordinal = indices[column] {
                    if column > 0 {
                        let connected = indices[column - 1] != nil
                        let gap = connected && path.jumpAfter.contains(selection.reverse ? ordinal : ordinal - 1)
                        Text(connected ? (gap ? "⋯" : "─") : "")
                            .lineLimit(1).font(.caption).minimumScaleFactor(0.65)
                            .frame(width: layout.gap).foregroundStyle(.secondary)
                            .accessibilityLabel("Jump").accessibilityHidden(!gap)
                            .help(gap ? "Unresolved jump" : "Consecutive steps")
                    }
                    cell(path, index: index, ordinal: ordinal, width: layout.cellWidth)
                } else {
                    Color.clear.frame(width: layout.cellWidth + (column == 0 ? 0 : layout.gap), height: 24)
                }
            }
            Text(path.steps.isEmpty || indices.contains(last) ? "" : "…").frame(width: 12)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
    }

    private func cell(_ path: GFAPath, index: Int, ordinal: Int, width: CGFloat) -> some View {
        let step = path.steps[ordinal].displayed(reverse: selection.reverse)
        let active = index == snapshot.key.pathIndex && ordinal == snapshot.key.stepIndex
        let match = snapshot.highlights(path, step: ordinal)
        let label = "\(path.id), step \(ordinal + 1), \(step.id), \(step.reverse ? "reverse" : "forward")"
        let shape = RoundedRectangle(cornerRadius: 5)
        return Button { select(index, ordinal) } label: {
            Text(verbatim: step.label)
                .lineLimit(1).truncationMode(.middle).font(.callout.monospaced().weight(match || active ? .semibold : .regular))
                .frame(width: width, height: 24)
                .background(active ? Color.accentColor.opacity(0.17) : .clear, in: shape)
                .overlay(shape.stroke(active ? Color.accentColor : match ? .secondary : .clear,
                                      lineWidth: active ? 1.5 : 1))
                .contentShape(shape)
        }
        .buttonStyle(.plain).help(label)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "Anchor step" : match ? "Matches selection" : "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func select(_ path: Int, _ step: Int) {
        guard graph.paths[path].steps.indices.contains(step) else { return }
        selection = PanSelection(pathIndex: path, stepIndex: step,
                                 segmentID: graph.paths[path].steps[step].id, reverse: selection.reverse)
    }
}

@MainActor
private struct PangenomeGraphFan: View {
    typealias Edge = PangenomeGraphSnapshot.Edge
    let graph: GFAGraph
    let snapshot: PangenomeGraphSnapshot
    @Binding var selection: PanSelection
    @State private var page = 0
    private let pageSize = 3

    var body: some View {
        let pages = max(1, (max(snapshot.incoming.count, snapshot.outgoing.count) + pageSize - 1) / pageSize)
        let offset = min(page, pages - 1) * pageSize
        let left = Array(snapshot.incoming.dropFirst(offset).prefix(pageSize))
        let right = Array(snapshot.outgoing.dropFirst(offset).prefix(pageSize))
        let rows = max(2, left.count, right.count)
        VStack(spacing: 4) {
            HStack {
                Text("Previous").frame(maxWidth: 132)
                Spacer(minLength: 0)
                Text("Selected segment").frame(maxWidth: 132)
                Spacer(minLength: 0)
                Text("Outgoing")
                    .frame(maxWidth: 132)
            }.font(.caption).foregroundStyle(.secondary)
            GeometryReader { proxy in
                let size = proxy.size
                let width = min(132, size.width * 0.28)
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                ZStack {
                    column(left, incoming: true, size: size, width: width)
                    column(right, incoming: false, size: size, width: width)
                    mark(snapshot.focus, detail: length(snapshot.focus), active: true, width: width)
                        .position(center)
                }
            }.frame(height: CGFloat(rows * 44))
            if left.isEmpty && right.isEmpty && !snapshot.clippedEdges {
                Text("No links or jumps").foregroundStyle(.secondary)
            }
            if pages > 1 {
                HStack {
                    Button("Previous links", systemImage: "chevron.left") { page -= 1 }.disabled(page == 0)
                    Text("Links · page \(min(page + 1, pages)) of \(pages)").font(.caption)
                    Button("Next links", systemImage: "chevron.right") { page += 1 }.disabled(page + 1 >= pages)
                }.labelStyle(.iconOnly)
            }
            if snapshot.clippedEdges { Text("Clipped to 100 records plus the anchor continuation.").font(.caption) }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .onChange(of: snapshot.focus) { page = 0 }
    }

    private func column(_ edges: [Edge], incoming: Bool, size: CGSize, width: CGFloat) -> some View {
        ForEach(edges.indices, id: \.self) { i in
            let edge = edges[i]
            let step = edge.endpoint
            let active = !incoming && !edge.jump && step == snapshot.key.branch
            let y = size.height / 2 + (CGFloat(i) - CGFloat(edges.count - 1) / 2) * 44
            let target = CGPoint(x: incoming ? width / 2 : size.width - width / 2, y: y)
            let source = CGPoint(x: size.width / 2, y: size.height / 2)
            connector(from: incoming ? target : source, to: incoming ? source : target,
                      fromStep: incoming ? step : snapshot.focus, toStep: incoming ? snapshot.focus : step,
                      width: width, jump: edge.jump, active: active, incoming: incoming)
            endpoint(edge, incoming: incoming, active: active, width: width)
            .position(target)
        }
    }

    private func endpoint(_ edge: Edge, incoming: Bool, active: Bool, width: CGFloat) -> some View {
        let step = edge.endpoint
        let local = graph.paths.first?.gbzOrigin != nil
        let count = (local ? snapshot.branchVisits : snapshot.branchRecords)[step, default: 0]
        let unit = local ? "visit" : "record"
        let observed = (shortSequence(step).map { $0 + " · " } ?? "") + "\(count) \(unit)\(count == 1 ? "" : "s")"
        let detail = edge.jump ? "Jump \(edge.overlap)" : length(step) + (edge.overlap == "0M" ? "" : " · " + edge.overlap)
        let chooseBranch = !incoming && !edge.jump && !graph.paths.isEmpty
        let action = chooseBranch ? "Select branch to " : "Go to "
        let description = action + step.label + ", " + detail + (chooseBranch ? ", " + observed : "")
        return Button {
            if chooseBranch {
                selection.branch = active ? nil : step
            } else if incoming, let p = snapshot.key.pathIndex, let i = snapshot.key.stepIndex,
                      graph.paths[p].steps.indices.contains(i + (selection.reverse ? 1 : -1)),
                      graph.paths[p].steps[i + (selection.reverse ? 1 : -1)].displayed(reverse: selection.reverse) == step,
                      graph.paths[p].jumpAfter.contains(selection.reverse ? i : i - 1) == edge.jump {
                selection = PanSelection(pathIndex: p, stepIndex: i + (selection.reverse ? 1 : -1),
                                         segmentID: step.id, reverse: selection.reverse)
            } else {
                selection = PanSelection(segmentID: step.id, reverse: selection.reverse,
                                         segmentReverse: step.reverse != selection.reverse)
            }
        } label: {
            mark(step, detail: chooseBranch ? observed : detail, active: active, width: width)
        }
        .buttonStyle(.plain)
        .accessibilityLabel((incoming ? "Incoming. " : "Outgoing. ") + description)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(description)
        .contextMenu {
            Button("Center on \(step.label)") {
                selection = PanSelection(segmentID: step.id, reverse: selection.reverse,
                                         segmentReverse: step.reverse != selection.reverse)
            }
        }
    }

    private func mark(_ step: GFAStep, detail: String, active: Bool, width: CGFloat) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: active ? "circle.inset.filled" : "circle")
                    .font(.caption)
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: step.label)
                    .font(.body.monospaced().weight(active ? .semibold : .regular))
                    .truncationMode(.middle)
            }
            Text(verbatim: detail).font(.caption).foregroundStyle(active ? Color.primary : Color.secondary)
        }
        .lineLimit(1).frame(width: width, height: 38)
        .contentShape(Rectangle())
    }

    private func shortSequence(_ step: GFAStep) -> String? {
        guard let length = graph.segment(step.id)?.length, length <= 4 else { return nil }
        return try? graph.sequence(for: step)
    }

    private func length(_ step: GFAStep) -> String {
        if let bases = shortSequence(step) { return bases + " · \(bases.utf8.count) bp" }
        return lengthLabel(step)
    }

    private func lengthLabel(_ step: GFAStep) -> String {
        graph.segment(step.id)?.length.map { "\($0) bp" } ?? "? bp"
    }

    private func labelInset(_ step: GFAStep, _ width: CGFloat) -> CGFloat {
        // GFA identifiers are ASCII and the node labels use the system monospaced font.
        min(width / 2 + 2, CGFloat(step.id.utf8.count + 1) * 4.5 + 15)
    }

    private func connector(
        from: CGPoint, to: CGPoint, fromStep: GFAStep, toStep: GFAStep, width: CGFloat, jump: Bool, active: Bool, incoming: Bool
    ) -> some View {
        // Join the title line. The detail line runs underneath the edge.
        let start = CGPoint(x: from.x + labelInset(fromStep, width), y: from.y - 7)
        let end = CGPoint(x: to.x - labelInset(toStep, width), y: to.y - 7)
        let middle = (start.x + end.x) / 2
        let color = active ? Color.accentColor : Color.secondary
        let weighted = !incoming && graph.paths.first?.gbzOrigin != nil
        let share = CGFloat(snapshot.branchVisits[toStep, default: 0]) / CGFloat(max(1, snapshot.branchVisits.values.reduce(0, +)))
        let thickness = weighted ? 1 + share * 3 : (active ? 1.75 : 1)
        return ZStack {
            Path { path in
                path.move(to: start)
                path.addCurve(to: end, control1: CGPoint(x: middle, y: start.y),
                              control2: CGPoint(x: middle, y: end.y))
            }
            .stroke(color, style: StrokeStyle(lineWidth: thickness, dash: jump ? [4, 4] : []))
            Path { arrow in
                arrow.move(to: end)
                arrow.addLine(to: CGPoint(x: end.x - 6, y: end.y - 4))
                arrow.addLine(to: CGPoint(x: end.x - 6, y: end.y + 4))
                arrow.closeSubpath()
            }.fill(color)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
