// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

struct SubwayModeBar: View {
    @Binding var map: Bool
    var table: Binding<Bool>? = nil
    var stops: Binding<Bool>? = nil
    var comparison: Binding<Bool>? = nil
    @State private var help = false

    private var modePicker: some View {
        Picker("Graph view", selection: Binding(get: {
            table?.wrappedValue == true ? 2 : map ? (stops?.wrappedValue == true ? 3 : comparison?.wrappedValue == true ? 4 : 0) : 1
        }, set: { mode in
            comparison?.wrappedValue = mode == 4
            table?.wrappedValue = mode == 2
            stops?.wrappedValue = mode == 3
            map = mode != 1
        })) {
            if comparison != nil { Text("Compare").tag(4) }
            Text("Subway map").tag(0)
            if stops != nil { Text("Local stops").tag(3) }
            if table != nil { Text("Routes").tag(2) }
            Text("Graph details").tag(1)
        }.labelsHidden()
    }

    var body: some View {
        HStack {
            ViewThatFits(in: .horizontal) {
                modePicker.pickerStyle(.segmented).fixedSize()
                modePicker.pickerStyle(.menu).fixedSize()
            }
            Spacer(minLength: 4)
            Button("How to read", systemImage: "questionmark.circle") { help.toggle() }
                .buttonStyle(.borderless).fixedSize()
                .popover(isPresented: $help) {
                    VStack(alignment: .leading, spacing: 10) {
                        if map && comparison?.wrappedValue == true && table?.wrappedValue != true && stops?.wrappedValue != true {
                            Text("Compare haplotypes").fontWeight(.semibold)
                            Text("Each column compares the recorded route between two shared graph segments. Grey follows the reference. Blue takes another route. Numbers distinguish alternatives within a column.")
                            Text("Purple spans link blocks with missing boundaries. ↷ skips reference bases. ≠ takes a different route across blocks. ↶ flags a direction change. ↗ means check the placement.")
                            Text("Repeated endpoints prevent a unique comparison. A gap in the evidence does not imply a deletion. Select a block for details or pin two names beside the reference.")
                        } else if table?.wrappedValue == true {
                            Text("Comparing routes").fontWeight(.semibold)
                            Text("Rows group visits through the same local stops. Line numbers link rows to the map. Select a row to compare it with the pinned path. Choose Follow example to pin that path.")
                            Text("The shaded center marks the focus. A dot matches the pinned route. Bold letters and ≠ on either side mark differences. Squares represent longer segments and dashes mark missing context.")
                            Text("Underlines mark different segments or orientations at the same step offset. The comparison skips the focus and missing steps. These are graph steps, without a base alignment.")
                        } else if map, stops?.wrappedValue == false {
                            Text("Subway map").fontWeight(.semibold)
                            Text("Pinch or Option-scroll to zoom around the pointer. Drag to pan. Click a reference base to inspect it. Enter a width in bases beside the zoom slider.")
                            if comparison == nil {
                                Text("Up to five sampled walks connect the same two end segments as the reference. Examples can change with the interval. Select a name to highlight its line.")
                            } else {
                                Text("Choose All to see individual haplotypes. Expand a group to trace its members. A bypass avoids the selected feature’s nodes on that route.")
                            }
                            Text("Bends mark differences between ordered shared segments. Nearby bends merge on screen. Widths are schematic. Lengths count actual bases on each walk.")
                            Text("Beyond 100 kb or across reference gaps the map shows reference density. Local stops, Routes and Graph details follow the selected position.")
                        } else if map {
                            Text("Reading the subway map").fontWeight(.semibold)
                            Text("Each stop is an oriented DNA segment. The dot marks the focus. Numbers below stops identify lines. Lines connect only at a shared stop. Spacing is schematic.")
                            if table != nil {
                                Text("Choose Subway map for continuous zoom. Counts stay local to the focused segment.")
                            }
                            Text("Select a branch to compare samples in the inspector. Select a line number to trace the route. Follow opens an example path. Choose a stop to move along that example.")
                        } else {
                            Text("Graph details").fontWeight(.semibold)
                            Text("Links show possible connections. Recorded paths show which connections a sequence follows. Choose a visit to follow that path.")
                        }
                        Text("Counting visits").fontWeight(.semibold)
                        Text("Each pass through the focus counts once, including repeats and references. Haplotype counts exclude references. One haplotype can take several local routes. Counts cannot estimate population frequencies.")
                        Text("Opposite visits are read as reverse complements. Direction alone cannot establish an inversion. A route may end at a window edge, a gap or a path end.")
                    }.font(ContentTypographyModel.shared.font(for: .body))
                        .frame(width: 352, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding()
                }
        }.controlSize(.small).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 6)
    }
}

struct PangenomeSubwayView: View {
    let graph: GFAGraph
    let snapshot: PangenomeGraphSnapshot
    @Binding var selection: PanSelection
    let reference: Int?
    let referenceName: String?
    var anchor: UInt64? = nil
    @State private var trace: Int?
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let set = snapshot.subway, !set.routes.isEmpty {
                        choices(set)
                        SubwayDiagram(graph: graph, snapshot: snapshot, routes: set.routes,
                                      width: max(1, geometry.size.width - 36), trace: $trace, selection: $selection)
                        legend(set)
                    } else {
                        Text(snapshot.subway?.visits == 0 ? "No recorded paths through this segment." :
                                "Too many visits to draw individual routes here.").font(heading)
                            .help("Choose Graph details to explore the surrounding links.")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }.onChange(of: snapshot.key) { trace = nil }
    }

    private func choices(_ set: SubwayRoutes) -> some View {
        let followed = set.routes.first(where: \.followed)?.nextStep
        let next = snapshot.branchVisits.keys.sorted { a, b in
            if (a == followed) != (b == followed) { return a == followed }
            if (a == snapshot.key.branch) != (b == snapshot.key.branch) { return a == snapshot.key.branch }
            let x = snapshot.branchVisits[a, default: 0], y = snapshot.branchVisits[b, default: 0]
            return x == y ? a.label < b.label : x > y
        }
        let labels = next.map { SubwayDrawing.label($0, in: graph) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let base = anchor ?? snapshot.splitBase(in: graph, reference: reference) {
                    if !next.isEmpty, next.allSatisfy({ graph.segment($0.id)?.length == 1 }), base < UInt64.max {
                        Text("Choices at \(referenceName ?? "reference") base \(base + 1)").font(heading)
                    } else {
                        Text("Next sequence after base \(base)").font(heading)
                    }
                } else {
                    Text(next.isEmpty ? "Recorded routes" : "Next sequence").font(heading)
                }
                Spacer(minLength: 4)
                if snapshot.key.branch != nil {
                    Button("Show all branches") { choose(nil) }.buttonStyle(.link)
                }
            }
            if !next.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 7) {
                        ForEach(next.prefix(8), id: \.self) { step in
                            let active = snapshot.key.branch == step
                            let name = SubwayDrawing.label(step, in: graph)
                            let unique = labels.filter { $0 == name }.count == 1
                            Button { choose(active ? nil : step) } label: {
                                HStack(spacing: 5) {
                                    if active { Image(systemName: "checkmark") }
                                    Text(verbatim: unique ? name : name + " · " + step.label).fontWeight(.bold)
                                    let names = set.branchReferences[step, default: []]
                                    if !names.isEmpty {
                                        let namesLabel = names.joined(separator: ", ")
                                        Text(verbatim: namesLabel.count <= 22 ? namesLabel : String(namesLabel.prefix(21)) + "…")
                                            .help(namesLabel)
                                    } else if step == followed {
                                        Text("Following")
                                    }
                                    let count = snapshot.branchVisits[step, default: 0]
                                    Text(count == 1 ? "1 visit" : "\(count.formatted()) visits").monospacedDigit()
                                    if let copies = set.branchCopies[step], reference != nil {
                                        Text(copies == 1 ? "· 1 haplotype" : "· \(copies.formatted()) haplotypes")
                                    }
                                }.fixedSize()
                            }.fixedSize()
                                .help("Compare visits continuing to " + step.label + ". Visits include repeats and references. Haplotype counts exclude references.")
                                .accessibilityHint("Compare samples taking this branch in the inspector.")
                        }
                        if next.count > 8 || snapshot.clippedEdges { Text("More in Graph details").font(detail) }
                    }.padding(.vertical, 3).padding(.horizontal, 1)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choose(_ step: GFAStep?) {
        var value = snapshot.key
        value.branch = step
        if graph.accepts(value) { selection = value; trace = nil }
    }

    private func legend(_ set: SubwayRoutes) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Local routes").font(heading)
                    .help("Each line groups recorded visits through nearby stops. Select a line to trace it.")
                Spacer()
                if trace != nil { Button("End trace") { trace = nil }.buttonStyle(.link) }
                Text("\(set.visits - set.omitted) of \(set.visits) \(set.visits == 1 ? "visit" : "visits")")
                    .monospacedDigit().help("Visits include repeated passes and references.")
            }
            if set.omitted > 0 {
                Text(set.omitted == 1 ? "1 visit omitted" : "\(set.omitted) visits omitted").font(detail)
                    .help("These visits follow routes outside the displayed set.")
            }
            if let trace, set.routes.indices.contains(trace) {
                let route = set.routes[trace]
                let status = snapshot.key.branch.map { $0 == route.nextStep ? " · Takes this branch" : " · Takes a different branch" } ?? ""
                Text(verbatim: "Line " + String(trace + 1) + status + "    Left · " + route.left.rawValue + "    Right · " + route.right.rawValue)
                    .font(detail).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            ForEach(set.routes.indices, id: \.self) { i in
                row(i, set.routes[i])
            }
        }
    }

    private func row(_ i: Int, _ route: SubwayRoutes.Route) -> some View {
        let path = graph.paths[route.pathIndex]
        let selected = trace == i
        let next = route.nextStep.map { SubwayDrawing.label($0, in: graph) } ?? route.right.rawValue
        let other = route.referenceNames.filter { $0 != path.sample }
        let notes = "Example " + path.id + "\nLeft edge · " + route.left.rawValue + "\nRight edge · " + route.right.rawValue
        return HStack(spacing: 8) {
            Button { trace = selected ? nil : i } label: {
                HStack(spacing: 8) {
                    Text("\(i + 1)").fontWeight(.semibold).frame(minWidth: 15)
                    Capsule().fill(SubwayDrawing.color(i)).frame(width: 25, height: 4)
                    if snapshot.key.branch != nil {
                        let matches = snapshot.key.branch == route.nextStep
                        Image(systemName: matches ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(matches ? Color.accentColor : Color.secondary)
                            .accessibilityLabel(matches ? "Takes selected branch" : "Outside selected branch")
                    }
                    Text(verbatim: "→ " + next).frame(minWidth: 49, alignment: .leading)
                    Text(verbatim: "Example · " + path.comparisonLabel).lineLimit(1).truncationMode(.middle)
                    if !other.isEmpty {
                        Text(verbatim: "Includes " + other.joined(separator: ", ")).font(detail).lineLimit(1)
                    }
                    if route.reverse {
                        Text("Reverse").font(detail).foregroundStyle(.secondary).lineLimit(1)
                            .help("The example is read in reverse relative to the recorded path.")
                    }
                    Spacer(minLength: 2)
                    if route.haplotypeCount > 0 && reference != nil {
                        Text(route.haplotypeCount == 1 ? "1 haplotype" : "\(route.haplotypeCount.formatted()) haplotypes")
                            .font(detail).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Text(route.count == 1 ? "1 visit" : "\(route.count.formatted()) visits").monospacedDigit().frame(minWidth: 74, alignment: .trailing)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Trace line \(i + 1). " + notes)
            if route.followed {
                Text("Following").foregroundStyle(.secondary).frame(minWidth: 70)
            } else {
                Button("Follow") { selection = route.target(at: route.center) }
                    .controlSize(.small).frame(minWidth: 70).help("Follow example path " + path.id)
            }
        }.padding(.vertical, 2).padding(.horizontal, 4)
            .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
}
