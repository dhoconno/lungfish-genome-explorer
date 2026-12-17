// SPDX-License-Identifier: MIT
import SwiftUI
import LungfishKit

struct GBZCohortHeader: View {
    let map: GBZCohortMap
    @Bindable var session: GBZCohortSession
    @State private var help = false

    var body: some View {
        let placed = map.members.filter { $0.trace != nil }.count
        let count = map.members.count
        Picker("Haplotype layout", selection: Binding(
            get: { !session.grouped ? 2 : session.acrossGenes && map.canCompareGenes ? 1 : 0 },
            set: { value in
                session.grouped = value != 2
                session.acrossGenes = value == 1
                session.expanded.removeAll()
            })) {
            Text(map.canCompareGenes ? "Feature" : "Grouped").tag(0)
            if map.canCompareGenes { Text("Across genes").tag(1) }
            Text("All \(count)").tag(2)
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
        Button {
            help.toggle()
        } label: {
            Label(placed == count ? "\(count) haplotypes" : "\(placed)/\(count) placed",
                  systemImage: map.limited ? "exclamationmark.triangle" : "info.circle")
        }.buttonStyle(.borderless)
            .popover(isPresented: $help) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("\(count) phased paths · \(placed) placed").fontWeight(.semibold)
                    Text("Each thin line is one sample and phase, including the reference. A bend marks different steps between ordered shared segments. Blank ends lack reliable anchors.")
                    Text("Choose a group to expand it. Choose a name to inspect fragments, repeated visits and annotations. Different lines in a group can follow different routes.")
                    if map.feature != nil {
                        Text("Candidate groups come from the selected feature’s annotations. A slash separates alternatives. Repeated labels can include paralogs. A bypass skips the reference feature’s nodes and may carry a different allele.")
                    }
                    if map.canCompareGenes {
                        Text("Across genes keeps candidates shared by all labelled genes on the assembly’s graph fragments. Conflicting means no candidate fits every label. This is not a recombination call.")
                    }
                    if map.limited { Text("A search limit was reached. Counts may be incomplete.") }
                }.padding().frame(width: 330).fixedSize(horizontal: false, vertical: true)
            }
        if map.limited { Text("Limited").foregroundStyle(.secondary) }
    }
}

struct GBZCohortView: View {
    let model: GBZState
    let map: GBZCohortMap
    let scale: GBZScale
    let interact: (GBZPanSurface.Input) -> Void
    @State private var inspecting: String?
    @State private var hovered: String?
    private var session: GBZCohortSession { model.cohort }
    private typealias Member = GBZCohortMap.Member
    private struct Lane: Identifiable {
        let name: String
        let group: Bool
        let members: [Member]
        var id: String { (group ? "group:" : "member:") + name }
    }

    private func category(_ member: Member) -> String {
        if session.acrossGenes && map.canCompareGenes { return member.consensus?.group ?? "Unavailable" }
        if map.feature != nil && member.labels != nil { return member.group }
        if member.trace == nil { return "Unplaced" }
        if member.trace?.bypass == true { return "Bypass" }
        if member.copies.count > 1 { return "Repeated match" }
        if member.crossings.count > 1 { return "Multiple crossings" }
        if member.crossings.count == 1 { return "Single crossing" }
        return "Internal anchors"
    }

    private var rows: [Lane] {
        if !session.grouped { return map.members.map { Lane(name: $0.id, group: false, members: [$0]) } }
        let groups = Dictionary(grouping: map.members, by: category)
        let first = map.members.first.map(category)
        let keys = groups.keys.sorted { a,b in
            if a == first || b == first { return a == first && a != b }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        return keys.flatMap { key -> [Lane] in
            let members = groups[key] ?? []
            let header = Lane(name: key, group: true, members: members)
            guard session.expanded.contains(key) else { return [header] }
            return [header] + members.map { Lane(name: $0.id, group: false, members: [$0]) }
        }
    }

    var body: some View {
        let lanes = rows
        let title = session.grouped ? (session.acrossGenes && map.canCompareGenes ? "Shared candidates" : map.hasHints ? "Candidate groups" : map.feature == nil ? "View crossings" : "Feature labels") : "Haplotype"
        return GeometryReader { geo in
            let names = min(242, max(156, geo.size.width * 0.25))
            let minimum = ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: session.grouped ? 24 : 16)
            let height = max(minimum, min(58, (geo.size.height - 26) / CGFloat(max(1, lanes.count))))
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(title).fontWeight(.medium).foregroundStyle(.secondary).lineLimit(1)
                        .frame(width: names, alignment: .leading)
                    axis
                }.frame(height: 25)
                Divider()
                ScrollView(.vertical) {
                    VStack(spacing: 0) {
                        ForEach(lanes) { lane in
                            HStack(spacing: 8) {
                                label(lane).frame(width: names, alignment: .leading)
                                rail(lane)
                            }
                            .frame(height: max(height, CGFloat(lane.members.count) * 3 + 8))
                            .background(hovered == lane.id ? Color.primary.opacity(0.05) : .clear)
                            .onHover { over in hovered = over ? lane.id : nil }
                            .overlay(alignment: .bottom) { Divider().opacity(0.4) }
                        }
                    }
                }
            }
        }
    }

    private func label(_ lane: Lane) -> some View {
        let open = session.expanded.contains(lane.name)
        let repeats = lane.members.filter { ($0.labels?.filter { !$0.related }.count ?? 0) > 1 || $0.copies.count > 1 }.count
        let matches = lane.members.first?.labels?.filter { !$0.related }.count ?? 0
        let visits = lane.members.first?.copies.count ?? 0
        let bypasses = lane.members.filter { $0.trace?.bypass == true || $0.crossings.contains { $0.bypass } }.count
        let reference = lane.members.contains { $0.isReference }
        let unplaced = lane.members.filter { $0.trace == nil }.count
        return Button {
            if lane.group {
                if open { session.expanded.remove(lane.name) }
                else { session.expanded.insert(lane.name) }
            } else { inspecting = lane.id }
        } label: {
            HStack(spacing: 5) {
                if lane.group { Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 10) }
                else { Circle().fill(tint(lane.members[0])).frame(width: 7, height: 7) }
                Text(verbatim: lane.name).lineLimit(1).truncationMode(.middle).fontWeight(reference ? .semibold : .regular)
                if reference { Image(systemName: "scope").accessibilityLabel("Includes reference") }
                if !lane.group, lane.members.first?.trace?.reverse == true { Image(systemName: "arrow.left").accessibilityLabel("Reverse") }
                Spacer(minLength: 0)
                if repeats > 0 {
                    let badge = lane.group ? "\(repeats)" : visits > 1 ? "\(visits) visits" : "\(matches) labels"
                    Label(bypasses > 0 && !lane.group ? String(visits > 1 ? visits : matches) : badge, systemImage: "square.on.square")
                        .accessibilityLabel(badge)
                        .fixedSize()
                        .foregroundStyle(.orange)
                        .help(lane.group ? "Haplotypes with repeated walks or multiple matching annotations" : "Inspect the separate locations. A label count does not establish copy number.")
                }
                if bypasses > 0 {
                    Label(lane.group ? "\(bypasses)" : "Bypass", systemImage: "arrow.turn.up.right")
                        .fixedSize()
                        .foregroundStyle(.purple).help("A recorded detour skips all selected reference feature nodes.")
                }
                if unplaced > 0 { Image(systemName: "questionmark.circle").accessibilityLabel("\(unplaced) unplaced") }
                if lane.group { Text("\(lane.members.count)").monospacedDigit().fontWeight(.medium).frame(minWidth: 16) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityHint(lane.group ? "Show or hide individual haplotypes" : "Inspect this haplotype and its crossings")
            .help(lane.group ? lane.members.map(\.id).joined(separator: ", ") : "Inspect " + lane.name + " · " + category(lane.members[0]))
            .popover(isPresented: Binding(get: { inspecting == lane.id }, set: { if !$0 { inspecting = nil } })) {
                GBZMemberDetails(model: model, map: map, member: lane.members[0])
            }
    }

    private func tint(_ member: Member) -> Color {
        if member.isReference { return .primary }
        let palette: [Color] = [.blue, .teal, .purple, .indigo, .orange, .pink, .cyan, .brown]
        let index = map.members.firstIndex { $0.id == member.id } ?? 1
        return palette[max(0, index - 1) % palette.count]
    }

    private var axis: some View {
        let ruler = model.page?.ruler
        return Canvas { context, size in
            let ticks = max(1, Int(size.width / 115))
            let letters = scale.range.count <= 80 && size.width / CGFloat(scale.range.count) >= 12
            if letters, let ruler, ruler.range.contains(scale.range.lowerBound), ruler.range.contains(scale.range.upperBound) {
                for base in scale.range {
                    let text = Text(verbatim: ruler.context(at: base)?.base ?? "·").font(.system(.callout, design: .monospaced))
                    context.draw(text, at: CGPoint(x: scale.center(of: base) * size.width, y: 12))
                }
            } else {
                for i in 0...ticks {
                    let f = Double(i) / Double(ticks)
                    let text = Text(verbatim: scale.base(at: f).formatted()).font(.system(size: 11, design: .monospaced))
                    context.draw(text, at: CGPoint(x: f * size.width, y: 12), anchor: i == 0 ? .leading : i == ticks ? .trailing : .center)
                }
            }
        }.overlay { GBZPanSurface(inset: 0, receive: interact) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Reference bases \(scale.range.lowerBound) through \(scale.range.upperBound)")
    }

    private func rail(_ lane: Lane) -> some View {
        let base = model.position
        return Canvas { context, size in
            let unit = size.width / CGFloat(scale.range.count)
            func x(_ pos: Int) -> CGFloat { CGFloat(pos - scale.range.lowerBound) * unit }
            if let feature = map.feature, feature.overlaps(scale.range) {
                let span = feature.clamped(to: scale.range)
                let rect = CGRect(x: x(span.lowerBound), y: 0, width: max(2, CGFloat(span.count) * unit), height: size.height)
                context.fill(Path(rect), with: .color(.accentColor.opacity(0.13)))
            }
            if scale.range.contains(base) {
                let marker = CGRect(x: x(base) + unit / 2, y: 0, width: 1, height: size.height)
                context.fill(Path(marker), with: .color(.accentColor.opacity(0.6)))
            }
            let n = lane.members.count
            let spacing = min(5, (size.height - 8) / CGFloat(n + 1))
            let lift = min(12, (size.height - CGFloat(n - 1) * spacing) * 0.43)
            for (i, member) in lane.members.enumerated() {
                let y = size.height / 2 + lift / 2 + (CGFloat(i) - CGFloat(n - 1) / 2) * spacing
                guard let trace = member.trace else {
                    let text = Text("Unplaced").foregroundColor(.secondary).font(.caption)
                    if n == 1 { context.draw(text, at: CGPoint(x: 3, y: size.height / 2), anchor: .leading) }
                    continue
                }
                let left = max(0, x(max(map.range.lowerBound, trace.covered.lowerBound)))
                let right = min(size.width, x(min(map.range.upperBound, trace.covered.upperBound) + 1))
                guard left < right else { continue }
                var line = Path()
                line.move(to: CGPoint(x: left, y: y))
                var pending: (CGFloat, CGFloat)?
                func bend(_ l: CGFloat, _ r: CGFloat) {
                    let dx = min((r - l) * 0.45, lift)
                    line.addLine(to: CGPoint(x: l, y: y))
                    line.addCurve(to: CGPoint(x: l + dx, y: y - lift),
                                  control1: CGPoint(x: l + dx / 2, y: y), control2: CGPoint(x: l + dx / 2, y: y - lift))
                    line.addLine(to: CGPoint(x: r - dx, y: y - lift))
                    line.addCurve(to: CGPoint(x: r, y: y),
                                  control1: CGPoint(x: r - dx / 2, y: y - lift), control2: CGPoint(x: r - dx / 2, y: y))
                }
                for d in trace.bends {
                    let a = x(d.lowerBound), b = x(d.upperBound)
                    if b < left { continue }
                    if a > right { break }
                    let extra = max(0, (4 - (b - a)) / 2)
                    let l = max(a - extra, left), r = min(b + extra, right)
                    if let (start,end) = pending {
                        if l < end + 1.5 { pending = (start, max(r,end)); continue }
                        bend(start,end)
                    }
                    pending = (l,r)
                }
                if let (start,end) = pending { bend(start,end) }
                line.addLine(to: CGPoint(x: right, y: y))
                let width = n > 1 ? min(2.2,spacing * 0.65) : 2.6
                context.stroke(line, with: .color(tint(member)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                // Distinguish repeat evidence from a simple bend. Only count
                // exact matches co-located on the displayed source fragment.
                if let f = map.feature, !lane.group {
                    let local = member.copies.filter { $0.pathIndex == trace.path && trace.source.overlaps($0.range) }
                    if local.count > 1 {
                        let x0 = x(f.lowerBound + f.count / 2)
                        let loop = Path(ellipseIn: CGRect(x: x0 - 5, y: y - 10, width: 10, height: 10))
                        context.stroke(loop, with: .color(.orange), lineWidth: 2.2)
                    }
                }
                if trace.bypass, let f = map.feature {
                    let center = x(f.lowerBound + f.count / 2)
                    let mark = Path(ellipseIn: CGRect(x: center - 3, y: y - lift - 3, width: 6, height: 6))
                    context.fill(mark, with: .color(Color(nsColor: .windowBackgroundColor)))
                    context.stroke(mark, with: .color(.purple), lineWidth: 1.5)
                }
            }
        }.clipped()
            .overlay { GBZPanSurface(inset: 0, passVertical: true, receive: interact) }
            .help("Click a reference position. Drag to pan, pinch or Option-scroll to zoom.")
    }
}
