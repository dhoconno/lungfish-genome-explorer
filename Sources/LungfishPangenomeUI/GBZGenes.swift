// SPDX-License-Identifier: MIT

import Foundation
import LungfishCore
import LungfishIO
import LungfishKit
import Observation
import SwiftUI

package struct GBZGeneSource: Hashable, Sendable {
    let url: URL
    let name: String
    let assembly: String?
    let accession: String?
    let project: URL
}

struct GBZGeneHit: Hashable, Sendable {
    let name: String
    let id: String
    let track: PanGBZ.Track
    let range: ClosedRange<Int>
    let strand: String
    var type = "gene"
    var renderKey: String?
    var trackID: String?
    var blocks: [ClosedRange<Int>] = []
    var qualifiers = [String: String]()

    var tint: Color {
        let c = (AnnotationType.from(rawString: type) ?? .custom).defaultColor
        return Color(red: Double(c.red), green: Double(c.green), blue: Double(c.blue))
    }
}

extension GBZGeneHit {
    var location: String {
        track.contig + " " + range.lowerBound.formatted() + "–" + range.upperBound.formatted() + "  " + strand
    }
}

/// The reference binding belongs to the project viewer. A reference change
/// invalidates all results, including any explicit assembly confirmation.
@MainActor @Observable
final class GBZGenes {
    let project: URL?
    var sources = [GBZGeneSource]()
    var source: GBZGeneSource?
    var reference = ""
    var confirmed = false
    var sourceError: String?
    var loading = false
    var searching = false
    var choosingSource = false
    var drawerQuery = UUID()
    var visibleKeys: Set<String>?
    var hiddenTracks = Set<String>()
    var details: ((String, Int64) -> AnyView?)?
    var onSelection: ((String?) -> Void)?
    var refreshID = UUID()
    var term = ""
    var selected: GBZGeneHit?
    var showsPaths = false
    var resumeDrawer = false
    func togglePaths() {
        if showsPaths {
            showsPaths = false
            if resumeDrawer { searching = true }
        } else {
            resumeDrawer = searching
            searching = false
            showsPaths = true
        }
    }
    var result: GBZGenePaths?
    var row: Int?
    var pathError: String?
    var filter = ""
    var onlySpanning = false

    init(project: URL?) { self.project = project }

    func clearGene() {
        selected = nil
        onSelection?(nil)
        showsPaths = false
        result = nil
        row = nil
        pathError = nil
        filter = ""
        onlySpanning = false
    }

    func bind(_ choice: GBZGeneSource?, to reference: String, confirmed: Bool = false) {
        if source != choice || self.reference != reference {
            clearGene()
            term = ""
            hiddenTracks = []
            visibleKeys = nil
        }
        self.reference = reference
        self.confirmed = confirmed
        source = choice
    }

    func discover(_ name: String) async {
        guard let project else { return }
        if reference != name { bind(nil, to: name); sources = []; searching = false }
        loading = true
        sourceError = nil
        defer { if reference == name { loading = false } }
        do {
            let list = try await PangenomeAnnotations.sources(project: project)
            guard !Task.isCancelled, name == reference else { return }
            sources = list
            if let source, list.contains(source) { return }
            let matches = list.filter { PangenomeAnnotations.matches(source: $0, reference: name) }
            bind(matches.count == 1 ? matches[0] : nil, to: name)
        } catch {
            if !Task.isCancelled { sourceError = error.localizedDescription }
        }
    }

    struct Request: Hashable {
        let source: GBZGeneSource
        let tracks: [PanGBZ.Track]
        let confirmed: Bool
        let term: String
        let range: ClosedRange<Int>?
        var types: Set<String>? = nil

        func read() async throws -> [GBZGeneHit] {
            try await PangenomeAnnotations.search(source: source, tracks: tracks, query: term,
                                                  range: range, confirmed: confirmed, types: types)
        }
    }

    func searchRequest(_ model: GBZState) -> Request? {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source, !query.isEmpty, reference == model.track.reference else { return nil }
        return Request(source: source, tracks: model.archive.tracks.filter { $0.reference == reference },
                       confirmed: confirmed, term: query, range: nil)
    }

    func select(_ hit: GBZGeneHit?, in model: GBZState) {
        clearGene()
        selected = hit
        if let hit {
            if !searching {
                term = hit.name
                drawerQuery = UUID()
            }
            onSelection?(hit.renderKey)
            model.displaySelection?()
        }
    }

    func open(_ hit: GBZGeneHit, in model: GBZState) {
        guard hit.track.reference == reference, source != nil else { return }
        clearGene()
        let mid = hit.range.lowerBound + (hit.range.count - 1) / 2
        model.open(hit.track, at: mid, span: min(1000, max(100, hit.range.count)))
        let pad = max(10, (3000 - hit.range.count) / 2, min(10_000, hit.range.count / 8))
        let window = max(hit.track.first, hit.range.lowerBound - pad)...min(hit.track.last, hit.range.upperBound + pad)
        model.overviewRange = window
        model.binWidth = 0
        select(hit, in: model)
    }

    func trace(_ hit: GBZGeneHit, archive: PanGBZ) async {
        guard selected == hit, result == nil else { return }
        pathError = nil
        let task = Task.detached(priority: .userInitiated) {
            try GBZGenePaths.query(archive, track: hit.track, range: hit.range)
        }
        do {
            let rows = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, selected == hit else { return }
            result = rows
        } catch {
            guard !Task.isCancelled, selected == hit else { return }
            pathError = error.localizedDescription
        }
    }

    var displayed: [GBZGenePaths.Row] {
        guard let result else { return [] }
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.rows.filter {
            (!onlySpanning || $0.status == .spanning) && (term.isEmpty ||
                $0.sample.localizedCaseInsensitiveContains(term) || $0.contig.localizedCaseInsensitiveContains(term))
        }
    }
}

struct GBZGeneMenu: View {
    let model: GBZState
    @Bindable var genes: GBZGenes
    @State private var confirm: GBZGeneSource?

    var body: some View {
        HStack(spacing: 3) {
            Button("Annotations", systemImage: "rectangle.bottomthird.inset.filled") {
                if genes.source == nil { genes.choosingSource = true }
                else { genes.searching.toggle() }
            }
            .help("Show or hide the reference annotation drawer")
            Button("Annotation source", systemImage: "chevron.down") {
                genes.choosingSource.toggle()
            }.labelStyle(.iconOnly)
            .help("Choose a project reference for annotations")
        }
        .popover(isPresented: $genes.choosingSource) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Annotations · " + model.track.reference).fontWeight(.semibold)
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        Task {
                            await genes.discover(model.track.reference)
                            genes.refreshID = UUID()
                        }
                    }.labelStyle(.iconOnly)
                }
                if let error = genes.sourceError {
                    Text(error)
                } else if genes.loading {
                    ProgressView("Reading project references…")
                } else if genes.sources.isEmpty {
                    Text("Add an annotated .lungfishref bundle to this project, then refresh.")
                } else {
                    Menu(genes.source?.name ?? "Choose a matching reference") {
                        ForEach(genes.sources, id: \.self) { source in
                            let matches = PangenomeAnnotations.matches(source: source, reference: model.track.reference)
                            let unknown = PangenomeAnnotations.requiresConfirmation(source: source)
                            Button(source.name + " · " + (source.assembly ?? source.accession ?? "Unspecified assembly")) {
                                if matches { genes.bind(source, to: model.track.reference) }
                                else { confirm = source }
                            }.disabled(!matches && !unknown)
                        }
                    }
                    if let choice = confirm {
                        Text("Only use " + choice.name + " if you have verified that its coordinates match " +
                             model.track.reference + ". No coordinate conversion is performed.")
                        HStack {
                            Button("Coordinates match") {
                                genes.bind(choice, to: model.track.reference, confirmed: true)
                                confirm = nil
                            }
                            Button("Cancel") { confirm = nil }
                        }
                    } else if genes.source != nil {
                        Button("Show Annotations") {
                            genes.choosingSource = false
                            genes.searching = true
                        }
                    }
                }
            }.frame(width: 340, alignment: .leading).padding()
        }
        .task(id: model.track.reference) { await genes.discover(model.track.reference) }
    }
}

struct GBZGeneLane: View {
    let model: GBZState
    let range: ClosedRange<Int>
    let compact: Bool
    var preview = false
    @State private var hits = [GBZGeneHit]()
    @State private var loaded: GBZGenes.Request?
    @State private var details: AnyView?
    @State private var choices = [GBZGeneHit]()
    @State private var error: String?
    @State private var hover: Int?

    var body: some View {
        let genes = model.genes
        if let source = genes.source, genes.reference == model.track.reference {
            let request = GBZGenes.Request(source: source, tracks: [model.track], confirmed: genes.confirmed,
                                           term: "", range: range, types: compact || range.count <= 5_000 ? [] : nil)
            let rows = displayRows(request)
            let selected = genes.selected
            VStack(alignment: .leading, spacing: 2) {
                if let error, loaded == request, !compact {
                    Text(verbatim: error).foregroundStyle(.secondary).lineLimit(2).help(error)
                } else if !rows.isEmpty {
                    if !compact {
                        HStack {
                            Text(source.name).lineLimit(1).truncationMode(.middle)
                            Text("· \(rows.count) \(request.types == nil ? "genes" : "features")")
                            if let base = hover {
                                let names = rows.lazy.filter { $0.blocks.contains { $0.contains(base) } }.prefix(4).map(\.name)
                                Text(names.joined(separator: ", ")).lineLimit(1)
                            }
                            Spacer()
                            if let selected, selected.track == model.track {
                                Button(selected.name + (genes.showsPaths ? " · Show graph" : " · Flanking paths")) {
                                    genes.togglePaths()
                                }.buttonStyle(.link)
                            }
                        }
                    }
                    GeometryReader { geo in
                        let width = max(geo.size.width, 1)
                        let marks = layout(rows, width: width)
                        Canvas { context, _ in
                            let key = selected?.renderKey
                            let ordered = key == nil ? marks : marks.filter { $0.0.renderKey != key } + marks.filter { $0.0.renderKey == key }
                            for (hit, rect) in ordered {
                                let chosen = selected?.renderKey != nil && selected?.renderKey == hit.renderKey
                                let path = Path(roundedRect: rect, cornerRadius: min(2, rect.width / 2))
                                context.fill(path, with: .color(hit.tint.opacity(chosen ? 0.65 : 0.36)))
                                if chosen { context.stroke(path, with: .color(.accentColor), lineWidth: 2) }
                                let label = hit.name + (hit.strand == "-" ? " ←" : hit.strand == "+" ? " →" : "")
                                if rect.width > CGFloat(label.count * 7 + 6), rect.minY < 30, !compact {
                                    context.draw(Text(verbatim: label).font(.system(size: 11, weight: .medium)),
                                                 at: CGPoint(x: rect.midX, y: rect.midY))
                                }
                            }
                        }.contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case let .active(point) = phase {
                                    hover = coordinate(point.x / width)
                                } else { hover = nil }
                            }
                            .onTapGesture { point in
                                var seen = Set<String>()
                                let all = marks.filter { $0.1.contains(point) && seen.insert($0.0.renderKey ?? $0.0.id).inserted }.map(\.0)
                                if all.count <= 1 {
                                    genes.select(all.first, in: model)
                                    if NSApp.currentEvent?.clickCount == 2, let hit = all.first,
                                       let track = hit.trackID, let key = hit.renderKey,
                                       let id = Int64(key.dropFirst(track.count + 1)) {
                                        details = genes.details?(track, id)
                                    }
                                } else { choices = all }
                            }
                            .accessibilityElement()
                            .accessibilityLabel("Annotations, " + source.name + ", " + rows.count.formatted() + " features")
                            .accessibilityHint("Open annotation table")
                            .accessibilityAction { genes.searching = true }
                            .popover(isPresented: Binding(get: { details != nil }, set: { if !$0 { details = nil } })) {
                                details
                            }
                            .popover(isPresented: Binding(get: { !choices.isEmpty }, set: { if !$0 { choices = [] } })) {
                                ScrollView {
                                    LazyVStack(alignment: .leading, spacing: 9) {
                                        ForEach(choices, id: \.self) { hit in
                                            Button(hit.type + " · " + hit.name + " · " + hit.id + " · " + hit.location) {
                                                choices = []
                                                genes.select(hit, in: model)
                                            }.buttonStyle(.link)
                                        }
                                    }.padding()
                                }.frame(width: 368, height: min(340, CGFloat(choices.count * 56 + 30)))
                            }
                    }
                    .frame(height: compact ? 12 : 45)
                    .help("Select a feature to inspect it. Double-click for details. Arrows indicate the annotated strand.")
                }
            }
            .font(ContentTypographyModel.shared.font(for: .detail))
            .task(id: request) {
                guard request != loaded else { return }
                choices = []
                details = nil
                hover = nil
                do {
                    try await Task.sleep(for: .milliseconds(85))
                    let found = try await request.read()
                    try Task.checkCancellation()
                    hits = found
                    error = nil
                    loaded = request
                } catch {
                    if !Task.isCancelled {
                        hits = []
                        self.error = error.localizedDescription
                        loaded = request
                    }
                }
            }
        }
    }

    private func displayRows(_ request: GBZGenes.Request) -> [GBZGeneHit] {
        guard !preview, loaded == request else { return [] }
        let genes = model.genes
        var rows = hits.filter { hit in
            !genes.hiddenTracks.contains(hit.trackID ?? "") && (genes.visibleKeys?.contains(hit.renderKey ?? "") ?? true)
        }
        if let hit = genes.selected, hit.track == model.track, hit.range.overlaps(range) {
            if !rows.contains(where: { $0.renderKey == hit.renderKey }) { rows.insert(hit, at: 0) }
        }
        return rows
    }

    private func layout(_ rows: [GBZGeneHit], width: CGFloat) -> [(GBZGeneHit, CGRect)] {
        let unit = width / Double(range.count)
        let layers = compact ? 1 : 3
        var ends = Array(repeating: -1.0, count: layers)
        return rows.flatMap { hit -> [(GBZGeneHit, CGRect)] in
            let bounded = hit.range.clamped(to: range)
            let x = Double(bounded.lowerBound - range.lowerBound) * unit
            let w = max(1, Double(bounded.count) * unit)
            let lane = ends.firstIndex(where: { $0 <= x }) ?? (layers - 1)
            ends[lane] = max(ends[lane], x + w + 1)
            return (hit.blocks.isEmpty ? [hit.range] : hit.blocks).compactMap { block in
                guard block.overlaps(range) else { return nil }
                let clipped = block.clamped(to: range)
                return (hit, CGRect(x: Double(clipped.lowerBound - range.lowerBound) * unit,
                                    y: CGFloat(lane) * 15 + 1, width: max(1, Double(clipped.count) * unit),
                                    height: compact ? 10 : 13))
            }
        }
    }

    private func coordinate(_ f: Double) -> Int {
        range.lowerBound + min(range.count - 1, Int(max(0, min(1, f)) * Double(range.count)))
    }
}

struct GBZGenePanel: View {
    let model: GBZState
    @Bindable var genes: GBZGenes
    let gene: GBZGeneHit
    @State private var showCounts = false

    private var flankHelp: some View {
        Button("About flanking paths", systemImage: "info.circle") { showCounts.toggle() }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .help("How visits and flanking bases are counted")
            .popover(isPresented: $showCounts) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Comparing paths").fontWeight(.semibold)
                    Text("The flanks are the reference bases just outside the feature. A path can visit a flank several times. Only paths touching at least one flank appear here.")
                    Text("The span includes gaps between annotation blocks. “Bases between” excludes the two flanking bases. A direct join has zero bases between them.")
                    Text("A spanning path alone cannot establish feature presence or function. A missing or unpaired flank cannot establish a deletion.")
                    Text("Select a row to inspect the source path and visit. Direction is relative to the recorded path.")
                }.font(ContentTypographyModel.shared.font(for: .body))
                    .frame(width: 320, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding()
            }
    }

    private func visitCount(_ value: Int) -> String {
        value == 1 ? "1 visit" : value.formatted() + " visits"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(gene.name).fontWeight(.semibold)
                Text(gene.location).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Show graph") { genes.togglePaths() }
            }
            if let result = genes.result {
                HStack(spacing: 6) {
                    let paths = result.distinctSpanningPaths
                    Text("Both flanks · \(visitCount(result.spanningVisits)) · \(paths) distinct \(paths == 1 ? "path" : "paths")")
                        .fontWeight(.medium).monospacedDigit()
                    flankHelp
                }
                Text("Left flank \(result.leftBase) · \(visitCount(result.leftVisits))    Right flank \(result.rightBase) · \(visitCount(result.rightVisits))")
                    .monospacedDigit()
                    .help("Reference bases immediately outside the feature. Paths touching neither flank are omitted.")
                let rows = genes.displayed
                HStack(spacing: 12) {
                    TextField("Find sample or contig", text: $genes.filter).textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                    Toggle("Both flanks", isOn: $genes.onlySpanning)
                        .help("Show only visits that reach both flanks. Otherwise, visits touching either flank are listed.")
                    Spacer()
                    Text("Flank matches · \(rows.count) of \(result.rows.count)").monospacedDigit()
                        .help("Only paths with at least one recorded flank are included.")
                }.controlSize(.small)
                Table(rows, selection: $genes.row) {
                    TableColumn("Sample") { row in
                        Text(verbatim: row.sample + (row.isReference ? " · ref" : "")).lineLimit(1)
                    }.width(min: 88, ideal: 130)
                    TableColumn("Copy") { row in
                        Text(row.phase.map(String.init) ?? "—")
                    }.width(46)
                    TableColumn("Contig", value: \.contig).width(min: 82, ideal: 124)
                    TableColumn("Traversal") { row in
                        Text(verbatim: row.baseCount == 0 ? "Direct join" : row.status.rawValue)
                    }.width(min: 100, ideal: 161)
                    TableColumn("Bases between") { row in
                        Text(row.baseCount?.formatted() ?? "—").monospacedDigit()
                    }.width(min: 90, ideal: 117)
                    TableColumn("Direction") { row in
                        Text(row.reverse ? "Reverse" : "Forward")
                    }.width(min: 70, ideal: 92)
                }
                .accessibilityHint("Only paths touching a flank are listed. Select a row to inspect the recorded visit.")
                .onChange(of: genes.filter) { genes.row = nil }
                .onChange(of: genes.onlySpanning) { genes.row = nil }
            } else if let error = genes.pathError {
                Text(error).fixedSize(horizontal: false, vertical: true)
                Spacer()
            } else {
                ProgressView("Tracing paths…")
                Spacer()
            }
        }
        .font(ContentTypographyModel.shared.font(for: .body))
        .padding(.horizontal, 14).padding(.vertical, 8)
        .task(id: gene) { await genes.trace(gene, archive: model.archive) }
    }
}

struct GBZGeneInspector: View {
    let model: GBZState
    let genes: GBZGenes
    let gene: GBZGeneHit

    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }

    private var strand: String {
        switch gene.strand {
        case "+": "Forward (+)"
        case "-": "Reverse (−)"
        default: "Unknown"
        }
    }

    private func value(_ keys: [String]) -> String? {
        for key in keys {
            guard let raw = gene.qualifiers[key] else { continue }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, value != "." { return value }
        }
        return nil
    }

    @ViewBuilder private var actions: some View {
        Button(genes.showsPaths ? "Show graph" : "Flanking paths") { genes.togglePaths() }
        if !genes.showsPaths {
            Button("Zoom to feature") { genes.open(gene, in: model) }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: gene.name).font(heading).textSelection(.enabled)
            if gene.id != gene.name, !gene.id.isEmpty, gene.id != "." {
                Text(verbatim: gene.id).font(detail).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !genes.showsPaths, let product = value(["product", "description", "Description"]),
               product != gene.name {
                Text(verbatim: product).font(detail).lineLimit(3).help(product).textSelection(.enabled)
            }
            ViewThatFits(in: .horizontal) {
                HStack { actions }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading) { actions }
            }.controlSize(.small)
            Divider()
            LabeledContent("Reference", value: gene.track.reference).textSelection(.enabled)
            Text(verbatim: gene.track.contig + " " + gene.range.lowerBound.formatted() + "–" + gene.range.upperBound.formatted())
                .monospacedDigit().textSelection(.enabled)
                .help("One-based reference coordinates, including both ends.")
            LabeledContent("Feature", value: gene.type)
            LabeledContent("Strand", value: strand)
            LabeledContent("Genomic span", value: gene.range.count.formatted() + " bp")
            if gene.blocks.count > 1 {
                LabeledContent("Blocks", value: gene.blocks.count.formatted())
                LabeledContent("Annotated bases", value: gene.blocks.reduce(0) { $0 + $1.count }.formatted())
                    .help("Sum of the block lengths. The genomic span also includes gaps between blocks.")
            }
            if !genes.showsPaths {
                if let biotype = value(["biotype"]) {
                    LabeledContent("Biotype", value: biotype).textSelection(.enabled)
                } else if let transcript = value(["transcript_biotype", "transcript_type"]) {
                    LabeledContent("Transcript type", value: transcript).textSelection(.enabled)
                } else if let geneType = value(["gene_biotype", "gene_type"]) {
                    LabeledContent("Gene type", value: geneType).textSelection(.enabled)
                }
            }
            if let source = genes.source {
                LabeledContent("Source", value: source.name).font(detail).foregroundStyle(.secondary)
                    .help(source.url.lastPathComponent)
                    .accessibilityHint(source.url.lastPathComponent)
            }
        }
    }

    private var qualifiers: some View {
        DisclosureGroup("Qualifiers (\(gene.qualifiers.count))") {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(gene.qualifiers.keys.sorted(), id: \.self) { key in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: key).font(detail).foregroundStyle(.secondary)
                        Text(verbatim: gene.qualifiers[key] ?? "")
                    }.textSelection(.enabled)
                }
            }.padding(.top, 6)
        }.id(gene)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                summary
                if !genes.showsPaths {
                    if !gene.qualifiers.isEmpty {
                        Divider()
                        qualifiers
                    }
                } else if let result = genes.result {
                    Divider()
                    Text("Flanking segments").fontWeight(.semibold)
                        .help("Select a row to inspect the source path and visit. An unpaired flank cannot establish a deletion.")
                    Text(result.leftAnchor.label + " → " + result.rightAnchor.label)
                    if let row = result.rows.first(where: { $0.id == genes.row }) {
                        Divider()
                        Text(row.sample + (row.isReference ? " · reference" : "")).fontWeight(.semibold)
                        Text(row.contig).textSelection(.enabled)
                        Text(row.status.rawValue)
                        if let count = row.baseCount { Text("\(count) bp between flanking bases") }
                        if let steps = row.stepCount { Text("\(steps) steps including flanks") }
                        Text("Archive path \(row.pathIndex) · fragment offset \(row.fragment)")
                        Text("GBWT handle \(row.entry.handle) · visit \(row.entry.offset)")
                        Text(row.reverse ? "Source direction · reverse" : "Source direction · forward")
                    }
                }
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


/// The App target owns the same native reference drawer for both viewer kinds.
/// Only validated project handles and coordinates cross the module boundary.
package struct PanFeatureContext: Hashable {
    let source: GBZGeneSource
    let tracks: [PanGBZ.Track]
    let confirmed: Bool
    let revision: UUID

    package func load() async throws -> GBZFeatureIndex {
        try await PangenomeAnnotations.index(source: source, tracks: tracks, confirmed: confirmed)
    }
}

extension PangenomeWorkspace {
    package var featureContext: PanFeatureContext? {
        guard let state = gbzState, let source = state.genes.source,
              state.genes.reference == state.track.reference else { return nil }
        return PanFeatureContext(source: source,
                                 tracks: state.archive.tracks.filter { $0.reference == state.track.reference },
                                 confirmed: state.genes.confirmed, revision: state.genes.refreshID)
    }

    package var featureContig: String? { gbzState?.track.contig }
    package var annotationFilter: String { gbzState?.genes.term ?? "" }
    package var annotationRequest: UUID? { gbzState?.genes.drawerQuery }
    package var wantsAnnotations: Bool { gbzState?.genes.searching == true }
    package func toggleAnnotations() {
        guard let state = gbzState else { return }
        if state.genes.source == nil { state.genes.choosingSource.toggle() }
        else { state.genes.searching.toggle() }
    }

    package func setFeaturePopover(_ handler: ((String, Int64) -> AnyView?)?) {
        gbzState?.genes.details = handler
    }

    package func setFeatureSelectionHandler(_ handler: ((String?) -> Void)?) {
        gbzState?.genes.onSelection = handler
    }
    package func filterFeatures(_ keys: Set<String>?) { gbzState?.genes.visibleKeys = keys }
    package func hideTracks(_ ids: Set<String>) { gbzState?.genes.hiddenTracks = ids }

    package func navigateFeature(track: PanGBZ.Track, start: Int, end: Int, name: String, id: String,
                                 type: String, strand: String, key: String?, trackID: String,
                                 qualifiers: [String: String], blocks: [ClosedRange<Int>]) {
        guard let state = gbzState, start >= track.first - 1, end <= track.last, end > start else { return }
        var hit = GBZGeneHit(name: name, id: id, track: track, range: (start + 1)...end, strand: strand)
        hit.type = type
        hit.renderKey = key
        hit.trackID = trackID
        hit.qualifiers = qualifiers
        hit.blocks = blocks
        state.genes.open(hit, in: state)
    }
}
