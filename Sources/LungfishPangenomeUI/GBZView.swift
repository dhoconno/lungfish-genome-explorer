// SPDX-License-Identifier: MIT

import LungfishIO
import LungfishKit
import SwiftUI

@MainActor
struct GBZView: View {
    let model: GBZState?
    let pane: PanPane

    var body: some View {
        Group {
            if let model {
                GBZHost(model: model, pane: pane).id(ObjectIdentifier(model))
            } else {
                ProgressView("Opening graph…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct GBZInspection: Hashable {
    let generation: UUID
    let selection: PanSelection?
}

@MainActor
private struct GBZHost: View {
    @Bindable var model: GBZState
    let pane: PanPane
    @State private var map = true
    @State private var choosing = false
    private var bodyFont: Font { ContentTypographyModel.shared.font(for: .body) }
    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }

    var body: some View {
        Group {
            switch pane {
            case .content: viewer
            case .inspector: inspector
            case .combined:
                HStack(spacing: 0) {
                    viewer
                    Divider()
                    inspector.frame(width: 285)
                }
            case .sidebar: EmptyView()
            }
        }.font(bodyFont)
    }

    private var showingTransit: Bool { map && !model.showsCatalogue && !model.localStops }

    private var viewer: some View {
        let request = GBZInspection(generation: model.generation, selection: model.selection)
        return GeometryReader { geometry in
            let compact = geometry.size.height < ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: 610)
            let slim = geometry.size.width < ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: 640)
            let narrow = geometry.size.width < ContentTypographyModel.shared.scaledPointSize(fromCanonicalPointSize: 870)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    navigation(narrow: narrow)
                    if let requested = model.reducedFrom {
                        Label("Dense region · local detail \(model.span) of \(requested) bp", systemImage: "magnifyingglass")
                            .font(detail).fixedSize(horizontal: false, vertical: true)
                    }
                    if let message = model.inputError {
                        Label(message, systemImage: "exclamationmark.triangle").font(detail)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, compact ? 4 : 9).background(.bar)
                Divider()
                GBZNavigator(model: model, compact: compact, slim: slim)
                Divider()
                if let gene = model.genes.selected, model.genes.showsPaths, gene.track == model.track {
                    GBZGenePanel(model: model, genes: model.genes, gene: gene)
                } else if let message = model.loadError {
                    failure(message)
                } else if let page = model.mountedPage {
                    // In a short viewport keep one coordinate ruler. Local stops and
                    // Graph details still expose the base and split inspector.
                    if !(compact && showingTransit) {
                        GBZOverview(model: model, page: page)
                            .id(page.identity)
                            .opacity(model.loaded ? 1 : 0)
                            .allowsHitTesting(model.loaded).accessibilityHidden(!model.loaded)
                        Divider()
                    }
                    if let snapshot = model.mountedSnapshot {
                        let binding = binding(snapshot, id: request.generation)
                        VStack(spacing: 0) {
                            SubwayModeBar(map: $map, table: $model.showsCatalogue, stops: $model.localStops,
                                comparison: model.cohort.index != nil && model.transitRange.count <= 100_000
                                    ? Binding(get: { model.cohort.comparing }, set: { model.cohort.comparing = $0 }) : nil)
                            Divider()
                            if model.showsCatalogue {
                                PangenomeSubwayTable(graph: page.graph, snapshot: snapshot, selection: binding)
                            } else if map && !model.localStops {
                                GBZTransitView(model: model, slim: slim)
                            } else if map {
                                PangenomeSubwayView(graph: page.graph, snapshot: snapshot, selection: binding, reference: page.ruler.pathIndex, referenceName: model.mountedTrack.reference, anchor: page.referenceBoundary(at: model.mountedPosition, for: snapshot.focus))
                            } else {
                                GBZStepSummary(page: page, snapshot: snapshot, selection: binding)
                                PangenomeGraphCanvas(graph: page.graph, snapshot: snapshot, selection: binding)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .disabled(!showingTransit && snapshot.key != request.selection)
                        .opacity(model.loaded || showingTransit ? 1 : 0.24)
                        .accessibilityHidden(!model.loaded && !showingTransit)
                        .overlay(alignment: .top) {
                            if let old = model.updatingFrom, !showingTransit {
                                HStack {
                                    Text(verbatim: "Loading…   Previous view · " + old)
                                    Button("Cancel") { model.cancel() }
                                }.padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    } else {
                        loading
                    }
                } else {
                    loading
                }
            }
        }
        .task { await model.cohort.prepare(model.archive.graph) }
        .task(id: request.generation) { await model.load(request.generation, prepareViewer: true) }
        .task(id: request) { await model.inspect(request.selection, generation: request.generation) }
    }

    private func binding(_ snapshot: PangenomeGraphSnapshot, id: UUID) -> Binding<PanSelection> {
        Binding(get: { snapshot.key }, set: { value in
            guard model.generation == id, model.selection == snapshot.key else { return }
            model.select(value)
        })
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.loaded, model.loadError == nil {
                GBZLocalSharingView(model: model)
                Divider()
            }
            selectedItem
        }
    }

    @ViewBuilder private var selectedItem: some View {
        let session = model.cohort
        if session.comparing, let id = session.selectedID,
           !model.genes.showsPaths, showingTransit, model.loadError == nil,
           session.ready == GBZCohortSession.Request(model), let cohort = session.map,
           let index = cohort.members.firstIndex(where: { $0.id == id }) {
            GBZComparisonInspector(model: model, map: cohort, memberIndex: index).id(id)
        } else if let gene = model.genes.selected, gene.track == model.track {
            GBZGeneInspector(model: model, genes: model.genes, gene: gene)
        } else if let message = model.loadError {
            Text(message).font(detail).padding()
        } else if let page = model.mountedPage, let snapshot = model.mountedSnapshot {
            let ready = model.loaded && model.selection == snapshot.key
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Local detail").font(heading)
                            .help("Counts apply to the focused segment. Paths bypassing this window may be missed.")
                        Spacer(minLength: 6)
                        GBZFindVisit(graph: page.graph, snapshot: snapshot,
                                     selection: binding(snapshot, id: model.generation))
                            .id(page.identity)
                    }

                }.padding(14)
                Divider()
                PangenomeGraphInspector(graph: page.graph, snapshot: snapshot, totals: page.totals,
                                        selection: binding(snapshot, id: model.generation), isLocal: true)
            }
            .opacity(ready ? 1 : 0).accessibilityHidden(!ready).disabled(!ready)
            .overlay { if !ready { loading } }
        } else {
            loading
        }
    }

    private var loading: some View {
        VStack(spacing: 8) {
            ProgressView(model.loaded ? "Finding walks…" : "Reading graph region…")
            if !model.loaded && pane != .inspector {
                Button("Cancel") { model.cancel() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 10) {
            Label("Region unavailable", systemImage: "exclamationmark.triangle").font(heading)
            Text(message).multilineTextAlignment(.center).textSelection(.enabled)
            HStack {
                Button("Try Again") { model.retry() }
                if model.span > 100 {
                    Button("Try 100 bp") { model.open(model.track, at: model.position, span: 100) }
                }
                Button("Suggested Region") { model.recommended() }
            }
        }
        .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func navigation(narrow: Bool) -> some View {
        let name = model.track.reference + " · " + model.track.contig
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Button("Back", systemImage: "arrow.left") { model.goBack() }
                    .labelStyle(.iconOnly)
                    .disabled(!model.canGoBack).help("Restore the previous position and selection")
                Button("Forward", systemImage: "arrow.right") { model.goForward() }
                    .labelStyle(.iconOnly).disabled(!model.canGoForward).help("Forward to the next selection")
                Button { choosing = true } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                }
                .help("Choose a reference and contig · " + name)
                .accessibilityLabel("Choose reference and contig, " + name)
                .popover(isPresented: $choosing) {
                    GBZTrackPicker(model: model, picking: $choosing, reference: model.track.reference)
                }
                if !narrow { Text("Go to").font(detail); positionSearch }
                if model.genes.project != nil {
                    if narrow { GBZGeneMenu(reference: model.track.reference, genes: model.genes).labelStyle(.iconOnly) }
                    else { GBZGeneMenu(reference: model.track.reference, genes: model.genes) }
                }
                Spacer(minLength: 0)
                if !narrow { detailControls }
                Menu {
                    ForEach(model.recent, id: \.self) { item in
                        let name = item.track.reference + " · " + item.track.contig
                        Button("\(name) · \(item.base) · \(item.span) bp") {
                            model.open(item.track, at: item.base, span: item.span)
                        }
                    }
                } label: {
                    Label("Recent positions", systemImage: "clock.arrow.circlepath")
                }.menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize()
                    .disabled(model.recent.isEmpty).help("Recent reference positions in this session")
                Button("Suggested region", systemImage: "house") { model.recommended() }
                    .labelStyle(.iconOnly).help("Return to the suggested region")
            }
            if narrow {
                HStack(spacing: 5) {
                    positionSearch
                    Spacer(minLength: 0)
                    detailControls
                }
            }
        }.controlSize(.small).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var positionSearch: some View {
        TextField("Feature, base or range", text: $model.text).textFieldStyle(.roundedBorder)
            .frame(minWidth: 75, idealWidth: 116, maxWidth: 155)
            .onSubmit { model.submit() }
            .help("Enter a feature name, feature_id=ID or a one-based position or range, such as contig:1,001-2,000")
            .accessibilityLabel("One-based position or range")
        Button("Go") { model.submit() }
    }

    @ViewBuilder private var detailControls: some View {
        Text("Detail").font(detail).foregroundStyle(.secondary).lineLimit(1)
        pans
    }

    @ViewBuilder private var pans: some View {
        Button("Previous window", systemImage: "chevron.left") { model.pan(towardEnd: false) }
            .labelStyle(.iconOnly).disabled(model.region?.range.lowerBound == model.track.first)
            .help("Previous reference window")
        Picker("Window width", selection: Binding(get: { model.span }, set: {
            model.preset($0)
        })) {
            Text("100 bp").tag(100)
            Text("1 kb").tag(1000)
            Text("5 kb").tag(5000)
            if ![100, 1000, 5000].contains(model.span) {
                Text("\(model.span) bp").tag(model.span)
            }
        }.labelsHidden().fixedSize().help("Zoom around the reference base")
        Button("Next window", systemImage: "chevron.right") { model.pan(towardEnd: true) }
            .labelStyle(.iconOnly).disabled(model.region?.range.upperBound == model.track.last)
            .help("Next reference window")
    }
}

/// Cap the result list without dropping the ability to choose an exact name.
private struct GBZTrackSearch: Hashable, Sendable {
    let reference: String
    let name: String

    @concurrent func hits(_ tracks: [PanGBZ.Track]) async throws -> [PanGBZ.Track] {
        if !name.isEmpty { try await Task.sleep(for: .milliseconds(90)) }
        var exact = [PanGBZ.Track](), partial = [PanGBZ.Track]()
        for (i, track) in tracks.enumerated() {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            guard track.reference == reference else { continue }
            if track.contig == name { exact.append(track) }
            else if partial.count < 101 && (name.isEmpty || track.contig.localizedCaseInsensitiveContains(name)) {
                partial.append(track)
            }
            if exact.count > 100 || (name.isEmpty && partial.count > 100) { break }
        }
        return Array((exact + partial).prefix(101))
    }
}

@MainActor
struct GBZTrackPicker: View {
    let model: GBZState
    @Binding var picking: Bool
    @State var reference: String
    var onChoose: ((PanGBZ.Track) -> Void)? = nil
    @State private var text = ""
    @State private var tracks = [PanGBZ.Track]()
    @State private var loaded: GBZTrackSearch?
    @State private var references = [String]()
    @FocusState private var focused: Bool

    var body: some View {
        let search = GBZTrackSearch(reference: reference, name: text)
        VStack(alignment: .leading, spacing: 9) {
            Picker("Reference", selection: $reference) {
                ForEach(references.isEmpty ? [reference] : references, id: \.self) { name in
                    Text(verbatim: name).tag(name)
                }
            }
            TextField("Find contig", text: $text).textFieldStyle(.roundedBorder).focused($focused)
                .help("New sequences open at their first base. Coordinates are specific to each reference.")
            if loaded != search {
                ProgressView("Finding contigs…")
            } else if tracks.isEmpty {
                Text("No matching contig in this reference.").foregroundStyle(.secondary)
            } else {
                List(tracks.prefix(100), id: \.self) { track in
                    Button {
                        let position = track == model.track ? model.position : track.first
                        if let onChoose { onChoose(track) }
                        else { model.open(track, at: position, span: model.span) }
                        picking = false
                    } label: {
                        HStack {
                            Text(verbatim: track.contig).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(track.first)–\(track.last)").monospacedDigit().foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(track.reference + " · " + track.contig)
                }.listStyle(.plain)
                if tracks.count > 100 { Text("First 100 results. Type the full contig name to narrow the list.").font(.callout) }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 335, height: 340).padding()
        .task {
            focused = true
            references = await Self.names(model.archive.tracks)
        }
        .task(id: search) {
            guard let hits = try? await search.hits(model.archive.tracks), !Task.isCancelled else { return }
            tracks = hits
            loaded = search
        }
    }

    @concurrent private static func names(_ tracks: [PanGBZ.Track]) async -> [String] {
        Set(tracks.map(\.reference)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Search only the selected segment or link. Never use the result count to
/// recompute support. A walk can visit this segment more than once.
struct GBZVisitSearch: Hashable, Sendable {
    let text: String

    @concurrent func results(_ graph: GFAGraph, matches: [GFAOccurrence]) async throws -> [GFAOccurrence] {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return Array(matches.prefix(101)) }
        var exact = [GFAOccurrence](), partial = [GFAOccurrence]()
        var previous: Int?
        var direct = false, contains = false
        for (i, visit) in matches.enumerated() {
            if i.isMultiple(of: 512) { try Task.checkCancellation() }
            if previous != visit.pathIndex {
                let path = graph.paths[visit.pathIndex]
                direct = value == path.sample || value == path.comparisonLabel || value == path.id
                contains = !direct && path.id.localizedCaseInsensitiveContains(value)
                previous = visit.pathIndex
            }
            if direct {
                exact.append(visit)
                if exact.count > 100 { break }
            } else if contains && partial.count <= 100 {
                partial.append(visit)
            }
        }
        return Array((exact + partial).prefix(101))
    }
}

@MainActor
private struct GBZFindVisit: View {
    let graph: GFAGraph
    let snapshot: PangenomeGraphSnapshot
    @Binding var selection: PanSelection
    @State private var showing = false
    @State private var text = ""
    @State private var visits = [GFAOccurrence]()
    @State private var loaded: GBZVisitSearch?
    @FocusState private var focused: Bool

    var body: some View {
        Button("Find sample", systemImage: "magnifyingglass") { showing = true }
            .controlSize(.small)
            .help("Find a sample or haplotype visiting this segment or branch in either direction")
            .popover(isPresented: $showing) { search }
    }

    private var search: some View {
        let request = GBZVisitSearch(text: text)
        return VStack(alignment: .leading, spacing: 8) {
            TextField("Sample or haplotype", text: $text).textFieldStyle(.roundedBorder).focused($focused)
                .help("Both orientations are included. Searching leaves the counts unchanged.")
            if request != loaded {
                ProgressView("Finding visits…")
            } else if visits.isEmpty {
                Text("No matching visit here. Other fragments may be outside this region.")
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                List(visits.prefix(100), id: \.self) { visit in
                    let path = graph.paths[visit.pathIndex]
                    Button {
                        var next = selection
                        next.pathIndex = visit.pathIndex
                        next.stepIndex = visit.stepIndex
                        next.segmentReverse = false
                        next.reverse = path.steps[visit.stepIndex] != snapshot.focus
                        showing = false
                        selection = next
                    } label: {
                        HStack {
                            Text(verbatim: path.comparisonLabel).lineLimit(1).truncationMode(.middle)
                            if let origin = path.gbzOrigin { Text("Path \(origin.pathIndex)").foregroundStyle(.secondary) }
                            Spacer()
                            Text("Step \(visit.stepIndex + 1)").monospacedDigit().foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(path.id)
                }.listStyle(.plain)
                if visits.count > 100 {
                    Text("First 100 visits shown. Narrow the search to find more.")
                        .font(ContentTypographyModel.shared.font(for: .detail))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 342, height: 310).padding()
        .onAppear { focused = true }
        .task(id: request) {
            guard let rows = try? await request.results(graph, matches: snapshot.matches + snapshot.reverseMatches), !Task.isCancelled else { return }
            visits = rows
            loaded = request
        }
    }
}
