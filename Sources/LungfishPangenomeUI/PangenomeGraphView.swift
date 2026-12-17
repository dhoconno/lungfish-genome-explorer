// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

@MainActor
package struct PangenomeGraphView: View {
    let graph: GFAGraph
    let pane: PanPane
    @State private var browsing = false
    @State private var locating = false
    @Binding var selection: PanSelection
    @State private var snapshot: PangenomeGraphSnapshot?
    @State private var totals: PangenomeGraphTotals?
    @State private var map = false
    @State private var showComponents = false
    @State private var showWarnings = false
    @State private var request: PangenomeGraphSearch
    @State private var hits = [Int]()
    @State private var loaded: PangenomeGraphSearch?
    @FocusState private var searching: Bool

    init(graph: GFAGraph, selection: Binding<PanSelection>, pane: PanPane = .combined) {
        self.pane = pane
        self.graph = graph
        self._selection = selection
        _request = State(initialValue: PangenomeGraphSearch(paths: !graph.paths.isEmpty))
    }

    package var body: some View {
        if pane == .sidebar {
            sidebar
        } else {
            layout
                .task {
                    if let result = try? await PangenomeGraphTotals.query(graph), !Task.isCancelled {
                        totals = result
                    }
                }
                .task(id: selection) { [selection] in
                    guard let value = try? await PangenomeGraphSnapshot.query(
                        graph, selection, inspector: pane != .content, canvas: pane != .inspector
                    ), !Task.isCancelled, selection == self.selection else { return }
                    snapshot = value
                }
        }
    }

    @ViewBuilder private var layout: some View {
        switch pane {
        case .combined:
            combined
        case .sidebar:
            sidebar
        case .content:
            VStack(spacing: 0) {
                navigationBar
                Divider()
                if let snapshot {
                    drawing(snapshot)
                        .disabled(snapshot.key != selection)
                } else {
                    progress
                }
            }
        case .inspector:
            if let snapshot {
                PangenomeGraphInspector(graph: graph, snapshot: snapshot, totals: totals, selection: $selection)
                    .disabled(snapshot.key != selection)
            } else {
                progress
            }
        }
    }

    private var progress: some View {
        ProgressView("Finding visits…").frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func drawing(_ snapshot: PangenomeGraphSnapshot) -> some View {
        VStack(spacing: 0) {
            if !graph.paths.isEmpty {
                SubwayModeBar(map: $map)
                Divider()
            }
            if map {
                PangenomeSubwayView(graph: graph, snapshot: snapshot, selection: $selection, reference: nil, referenceName: nil)
            } else {
                PangenomeGraphCanvas(graph: graph, snapshot: snapshot, selection: $selection)
            }
        }
    }

    private var combined: some View {
        VStack(spacing: 0) {
            overview
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: 205)
                Divider()
                if let snapshot {
                    drawing(snapshot)
                        .disabled(snapshot.key != selection)
                    Divider()
                    PangenomeGraphInspector(
                        graph: graph, snapshot: snapshot, totals: totals, selection: $selection
                    )
                    .frame(width: 248)
                    .disabled(snapshot.key != selection)
                } else {
                    ProgressView("Finding visits…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 930, minHeight: 520)
    }

    private var navigationBar: some View {
        let name = selection.pathIndex.map { graph.paths[$0].id } ?? graph.focus(selection).label
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Button("Find in Graph", systemImage: "magnifyingglass") { browsing.toggle() }
                    .help("Find a path, sample, segment or connected component")
                    .popover(isPresented: $browsing, arrowEdge: .bottom) {
                        sidebar.frame(width: 310, height: 400)
                            .onAppear { searching = true }
                    }
                Button("Go to Position…", systemImage: "scope") { locating.toggle() }
                    .help("Find a one-based position on a named contig or path")
                    .popover(isPresented: $locating, arrowEdge: .bottom) {
                        GraphPositionPicker(graph: graph, current: selection) { value in
                            selection = value
                            locating = false
                        }
                    }
                Spacer(minLength: 0)
                actions
            }
            HStack(spacing: 5) {
                Text(selection.pathIndex == nil ? "Segment" : "Following").foregroundStyle(.secondary)
                Text(verbatim: name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1).truncationMode(.middle).help(name)
                if let path = selection.pathIndex, let snapshot, snapshot.key == selection,
                   let offset = snapshot.offset {
                    let origin = graph.paths[path].origin
                    Text((origin == nil ? "· Local start " : "· Step starts at ") + (UInt64(origin ?? 0) + UInt64(offset) + 1).formatted())
                        .monospacedDigit().help("First base of this segment in the source orientation")
                }
            }
            Text(summary.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(.bar)
    }

    private var summary: [String] {
        func count(_ value: Int, _ label: String) -> String {
            "\(value.formatted()) \(label)" + (value == 1 ? "" : "s")
        }
        var facts = [count(graph.segments.count, "segment"), count(graph.links.count - graph.jumpCount, "link")]
        if graph.jumpCount > 0 { facts.append(count(graph.jumpCount, "jump")) }
        if graph.paths.isEmpty {
            facts.append("No recorded paths or samples")
        } else if let totals {
            if graph.paths.count > totals.walks { facts.append(count(graph.paths.count - totals.walks, "path")) }
            if totals.walks > 0 { facts.append(count(totals.walks, "walk record")) }
            facts.append(totals.mappedSummary)
        }
        return facts
    }

    private var overview: some View {
        HStack(spacing: 16) {
            Label("\(graph.segments.count) segment\(graph.segments.count == 1 ? "" : "s")", systemImage: "square.stack.3d.up")
            let linkCount = graph.links.count - graph.jumpCount
            Label("\(linkCount) link\(linkCount == 1 ? "" : "s")", systemImage: "point.3.connected.trianglepath.dotted")
            if graph.jumpCount > 0 {
                Text("\(graph.jumpCount) jump\(graph.jumpCount == 1 ? "" : "s")")
            }
            if graph.paths.isEmpty {
                Text("No recorded paths or samples").foregroundStyle(.secondary)
            } else if let totals {
                if graph.paths.count > totals.walks {
                    Label("\(graph.paths.count - totals.walks) path\(graph.paths.count - totals.walks == 1 ? "" : "s")", systemImage: "arrow.triangle.branch")
                }
                if totals.walks > 0 {
                    Label("\(totals.walks) walk record\(totals.walks == 1 ? "" : "s")", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                Label(
                    totals.mappedSummary,
                    systemImage: "person.2"
                )
            }
            Spacer()
            actions
        }
        .foregroundStyle(.primary)
        .font(.callout)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    @ViewBuilder private var actions: some View {
        if !graph.warnings.isEmpty {
            Button {
                showWarnings.toggle()
            } label: {
                Label("Warnings (\(graph.warningCount))", systemImage: "exclamationmark.triangle")
            }
            .popover(isPresented: $showWarnings) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(graph.warnings.indices, id: \.self) { index in
                            Text(verbatim: graph.warnings[index]).textSelection(.enabled)
                        }
                    }.padding()
                }.frame(width: 400, height: 240)
            }
        }
        Toggle(isOn: Binding(
            get: { selection.reverse },
            set: { value in
                var updated = selection
                updated.reverse = value
                updated.branch = nil
                selection = updated
            }
        )) {
            Label("Reverse View", systemImage: "arrow.left.arrow.right")
        }
        .toggleStyle(.button)
        .help("Reverse step order and complement bases. Source ordinals stay fixed.")
    }

    private var sidebar: some View {
        VStack(spacing: 10) {
            Button("Components…", systemImage: "square.grid.2x2") { showComponents = true }
                .popover(isPresented: $showComponents) {
                    ComponentPicker(graph: graph) { id in
                        let visit = graph.occurrences(of: id).first
                        request = PangenomeGraphSearch(paths: false, text: id)
                        browsing = false
                        selection = PanSelection(pathIndex: visit?.pathIndex, stepIndex: visit?.stepIndex, segmentID: id)
                    }
                }
            if !graph.paths.isEmpty {
                Picker("Browse", selection: $request.paths) {
                    Text("Paths").tag(true)
                    Text("Segments").tag(false)
                }
                .labelsHidden().pickerStyle(.segmented)
                .onChange(of: request.paths) { request.offset = 0; request.text = "" }
            } else {
                Text("Segments").font(.headline)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(request.paths ? "Find path or sample" : "Find segment", text: $request.text)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onChange(of: request.text) { request.offset = 0 }
                    .onSubmit {
                        if loaded == request, let index = hits.first { choose(index) }
                    }
                if !request.text.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { request.text = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
            .padding(7).background(.background, in: RoundedRectangle(cornerRadius: 8))
            .onKeyPress(.escape) { request.text = ""; return .handled }
            Divider()
            if loaded != request {
                ProgressView().controlSize(.small)
                Spacer()
            } else if hits.isEmpty {
                Text("No matching names. For a contig coordinate use Go to Position. Gene annotations are not searched.").foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(hits.prefix(PangenomeGraphSearch.pageSize), id: \.self) { index in
                            row(index)
                        }
                    }
                }
                .id(request.offset)
                if request.offset > 0 || hits.count > PangenomeGraphSearch.pageSize {
                    HStack {
                        Button("Previous", systemImage: "chevron.left") { request.offset -= PangenomeGraphSearch.pageSize }
                            .disabled(request.offset == 0)
                        Text("\(request.offset + 1)–\(request.offset + min(hits.count, PangenomeGraphSearch.pageSize))")
                            .font(.caption).monospacedDigit()
                        Button("Next", systemImage: "chevron.right") { request.offset += PangenomeGraphSearch.pageSize }
                            .disabled(hits.count <= PangenomeGraphSearch.pageSize)
                    }
                    .labelStyle(.iconOnly)
                }
            }
        }
        .padding(12)
        .task(id: request) { [request] in
            if !request.text.isEmpty { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled, let results = try? await request.results(graph),
                  !Task.isCancelled, request == self.request else { return }
            hits = results
            loaded = request
        }
    }

    private func row(_ index: Int) -> some View {
        let item = request.paths ? graph.paths[index].id : graph.segments[index].id
        let active = request.paths ? index == selection.pathIndex : item == selection.segmentID
        let length = request.paths ? graph.paths[index].length : graph.segments[index].length
        return Button {
            choose(index)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: active ? "checkmark.circle.fill" : request.paths ? "arrow.triangle.branch" : "square")
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                if request.paths, graph.paths[index].isWalk {
                    let path = graph.paths[index]
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: path.comparisonLabel)
                        Text(verbatim: path.comparisonDetail).font(.caption).foregroundStyle(.secondary)
                    }.lineLimit(1).truncationMode(.middle)
                } else {
                    Text(verbatim: item).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if let length, !request.paths || !graph.paths[index].isWalk {
                    Text("\(length) bp").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 7).padding(.vertical, 8)
            .background(active ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item)
        .accessibilityLabel(item)
        .accessibilityValue(length.map { "\($0) bases" } ?? "Length unknown")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func choose(_ index: Int) {
        browsing = false
        if request.paths {
            let path = graph.paths[index]
            guard !path.steps.isEmpty else { return }
            let step = selection.reverse ? path.steps.count - 1 : 0
            selection = PanSelection(
                pathIndex: index, stepIndex: step, segmentID: path.steps[step].id, reverse: selection.reverse
            )
        } else {
            let id = graph.segments[index].id
            let first = graph.occurrences(of: id).first
            let strand = first.map { graph.paths[$0.pathIndex].steps[$0.stepIndex].reverse } ?? false
            selection = PanSelection(segmentID: id, reverse: selection.reverse, segmentReverse: strand)
        }
    }
}

/// Weak components use L records, ignoring orientation. A scaffold jump never joins two components.
struct GraphComponents: Sendable {
    struct Group: Sendable {
        let first: Int
        var count: Int
        var visited: Bool
    }
    let groups: [Group]
    let pathless: [Int]

    @concurrent static func query(_ graph: GFAGraph) async throws -> Self {
        let n = graph.segments.count
        var parent = Array(repeating: -1, count: n)
        var index = [String: Int](minimumCapacity: n)
        for (i, segment) in graph.segments.enumerated() {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            index[segment.id] = i
        }
        func root(_ i: Int) -> Int {
            var node = i
            while parent[node] >= 0 { node = parent[node] }
            return node
        }
        for (i, edge) in graph.links.enumerated() {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            guard !edge.isJump, let from = index[edge.from.id], let to = index[edge.to.id] else { continue }
            var a = root(from), b = root(to)
            if a == b { continue }
            if parent[a] > parent[b] { swap(&a, &b) }
            parent[a] += parent[b]
            parent[b] = a
        }
        var groups = [Group]()
        var groupForRoot = Array(repeating: -1, count: n)
        for i in 0..<n {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            let r = root(i)
            if groupForRoot[r] == -1 {
                groupForRoot[r] = groups.count
                groups.append(Group(first: i, count: -parent[r], visited: false))
            }
            if !graph.occurrences(of: graph.segments[i].id).isEmpty {
                groups[groupForRoot[r]].visited = true
            }
        }
        return Self(groups: groups, pathless: groups.indices.filter { !groups[$0].visited })
    }
}

private struct ComponentPicker: View {
    let graph: GFAGraph
    let select: (String) -> Void
    @State private var result: GraphComponents?
    @State private var offset = 0
    @State private var pathlessOnly = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let result {
                Text("Components (\(result.groups.count))").font(.headline)
                Text("Links connect segments in either orientation. Jumps are excluded. Select a component to visit its first segment.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Without recorded paths (\(result.pathless.count))", isOn: $pathlessOnly)
                    .onChange(of: pathlessOnly) { offset = 0 }
                let count = pathlessOnly ? result.pathless.count : result.groups.count
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(min(offset, count)..<min(offset + 50, count), id: \.self) { row in
                            let i = pathlessOnly ? result.pathless[row] : row
                            let group = result.groups[i]
                            let name = graph.segments[group.first].id
                            Button {
                                select(name)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(verbatim: name).font(.body.monospaced()).lineLimit(1)
                                    Spacer()
                                    if !group.visited { Text("No path").foregroundStyle(.secondary) }
                                    Text(group.count == 1 ? "1 segment" : "\(group.count) segments")
                                }.padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(height: min(270, CGFloat(max(1, count)) * 40))
                if count > 50 {
                    HStack {
                        Button("Previous") { offset -= 50 }.disabled(offset == 0)
                        Spacer()
                        Text("\(offset + 1)–\(min(offset + 50, count)) of \(count)")
                        Spacer()
                        Button("Next") { offset += 50 }.disabled(offset + 50 >= count)
                    }
                }
            } else {
                ProgressView("Finding components…").controlSize(.small)
            }
        }
        .padding().frame(width: 355)
        .task {
            if let groups = try? await GraphComponents.query(graph), !Task.isCancelled { result = groups }
        }
    }
}

extension GFAPath {
    var origin: Int64? { isWalk ? start : nil }
    var positionHint: String {
        let lower = UInt64(origin ?? 0)
        let upper = lower + UInt64(length ?? 0)
        return origin == nil ? "Use a local base from 1 to \(upper.formatted())."
            : "This walk covers positions \((lower + 1).formatted())–\(upper.formatted())."
    }
}

/// Exact names only. Multiple assemblies and overlapping visits need a choice.
struct GraphLocus: Sendable {
    let target: PanSelection
    let name: String
    let detail: String

    static func number(_ value: String) -> Int64? {
        let parts = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ",", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts.count == 1 || (parts[0].count <= 3 && parts.dropFirst().allSatisfy { $0.count == 3 }),
              let n = Int64(parts.joined()), n > 0 else { return nil }
        return n
    }

    @concurrent static func find(_ query: String, graph: GFAGraph, current: PanSelection) async throws -> [Self] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let colon = text.lastIndex(of: ":")
        let name = colon.map { String(text[..<$0]) }
        let field = colon.map { String(text[text.index(after: $0)...]) } ?? text
        guard let base = number(field), name?.isEmpty != true else {
            throw PanError("Enter a positive position. Use the exact contig or path name followed by a colon and the position.")
        }
        var result = [Self]()
        let stable = graph.segment(current.segmentID)?.stableInterval
        for (i, path) in graph.paths.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            if let name {
                let qualified = path.sample.flatMap { sample in
                    path.haplotype.flatMap { phase in path.contig.map { sample + "#" + phase + "#" + $0 } }
                }
                let matchesWalk = path.origin != nil && (path.contig == name || qualified == name)
                guard matchesWalk || path.id == name else { continue }
            } else if current.pathIndex != i { continue }
            let start = path.origin ?? 0
            guard base > start else { continue }
            let n = base - start
            for hit in graph.occurrences(pathIndex: i, in: (n - 1)..<n, limit: 101) {
                let step = path.steps[hit.stepIndex]
                let key = PanSelection(pathIndex: i, stepIndex: hit.stepIndex, segmentID: step.id)
                result.append(Self(target: key, name: path.id, detail:
                    "\(step.label) · step \(hit.stepIndex + 1) · " + (path.origin == nil ? "local base " : "position ") + base.formatted()))
                if result.count > 100 { return result }
            }
        }
        if let axis = name ?? (current.pathIndex == nil ? stable?.name : nil) {
            for (i, segment) in graph.segments.enumerated() {
                if i.isMultiple(of: 256) { try Task.checkCancellation() }
                guard !segment.tags.isEmpty, let interval = segment.stableInterval,
                      interval.name == axis, interval.range.contains(base - 1) else { continue }
                result.append(Self(target: PanSelection(segmentID: segment.id), name: interval.name,
                    detail: "\(segment.id) · reported interval \(interval.range.lowerBound + 1)–\(interval.range.upperBound) · rank \(interval.rank)"))
                if result.count > 100 { break }
            }
        }
        return result
    }
}

@MainActor private struct GraphPositionPicker: View {
    let graph: GFAGraph
    let current: PanSelection
    let choose: (PanSelection) -> Void
    @State private var text = ""
    @State private var hits: [GraphLocus] = []
    @State private var message = ""
    @State private var loading = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Go to Position").font(.headline)
            TextField("Contig:position or position", text: $text)
                .focused($focused).onAppear { focused = true }
                .onChange(of: text) { hits = []; message = ""; loading = !text.isEmpty }
                .onSubmit { if !loading && hits.count == 1 { choose(hits[0].target) } }
            Text("Bases start at 1. Choose the matching assembly and step. Coordinates follow the original sequence.")
                .font(.callout).foregroundStyle(.secondary)
            if text.isEmpty {
                if let index = current.pathIndex {
                    let path = graph.paths[index]
                    Text(verbatim: path.id).textSelection(.enabled)
                    if path.length != nil { Text(path.positionHint) }
                    else { Text("Base positions are unavailable on this path. Try another path or go to a step.") }
                    if let axis = path.contig, let origin = path.origin {
                        Text(verbatim: "Example  \(axis):\(UInt64(origin) + 1)").foregroundStyle(.secondary)
                    }
                } else if let stable = graph.segment(current.segmentID)?.stableInterval {
                    Text(verbatim: "Example  \(stable.name):\(stable.range.lowerBound + 1)").textSelection(.enabled)
                } else { Text("Enter a named position or use Find in Graph to select a path first.") }
            } else if loading {
                ProgressView("Finding positions…").controlSize(.small)
            } else if !message.isEmpty {
                Text(verbatim: message).fixedSize(horizontal: false, vertical: true)
            } else {
                if hits.count > 100 { Text("Showing the first 100 hits. Enter a full path name to narrow the results.") }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(hits.prefix(100), id: \.target) { hit in
                            Button { choose(hit.target) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: hit.name).fontWeight(.medium)
                                    Text(verbatim: hit.detail).font(.callout).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }.frame(height: CGFloat(min(5, hits.count) * 54))
            }
        }
        .frame(width: 350, alignment: .leading).padding()
        .task(id: text) { [text] in
            guard !text.isEmpty else { return }
            do {
                try await Task.sleep(for: .milliseconds(130))
                let matches = try await GraphLocus.find(text, graph: graph, current: current)
                try Task.checkCancellation()
                hits = matches
                message = hits.isEmpty ? "No known sequence covers that position under this name. Check the contig, offset or path. Gene names require annotations." : ""
            } catch is CancellationError { return }
            catch { message = error.localizedDescription }
            loading = false
        }
    }
}
