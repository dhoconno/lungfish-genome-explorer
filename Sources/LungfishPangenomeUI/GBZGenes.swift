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
    var embeddedManifestSHA256: String? = nil
    var embeddedFiles = [String: GBZAnnotationIntegrity.Stamp]()

    var isEmbedded: Bool { embeddedManifestSHA256 != nil }
    var label: String { isEmbedded ? name + " · In pangenome" : name }
}

struct GBZGeneHit: Hashable, Sendable {
    let name: String
    let id: String
    let track: PanGBZ.Track
    let range: ClosedRange<Int>
    let strand: String
    // Navigation uses the portion available on the guide. The Inspector retains
    // the annotated coordinates and block lengths from the original sequence.
    var fullRange: ClosedRange<Int>?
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
    let bundle: GBZAnnotationBundle?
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

    init(project: URL?, bundle: GBZAnnotationBundle? = nil) {
        self.project = project
        self.bundle = bundle
    }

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
            let list = try await PangenomeAnnotations.sources(project: project, bundle: bundle, reference: name)
            guard !Task.isCancelled, name == reference else { return }
            // Refresh may reveal a newly attached annotation collection. Once
            // it is offered, keep an explicit override across further refreshes.
            let newlyEmbedded = !sources.contains(where: \.isEmbedded) && list.contains(where: \.isEmbedded)
            sources = list
            if !newlyEmbedded, let source, list.contains(source) { return }
            let matches = list.filter { PangenomeAnnotations.matches(source: $0, reference: name) }
            let embedded = matches.filter(\.isEmbedded)
            let preferred = embedded.isEmpty ? matches : embedded
            bind(preferred.count == 1 ? preferred[0] : nil, to: name)
        } catch {
            guard !Task.isCancelled, reference == name else { return }
            bind(nil, to: name)
            sources = []
            sourceError = error.localizedDescription
        }
    }

    func refresh(_ name: String) async {
        await discover(name)
        guard !Task.isCancelled, reference == name else { return }
        // A new drawer starts with its Viewport filter off and all tracks visible.
        visibleKeys = nil
        hiddenTracks = []
        refreshID = UUID()
    }

    struct Request: Hashable {
        let source: GBZGeneSource
        let tracks: [PanGBZ.Track]
        let confirmed: Bool
        let term: String
        let range: ClosedRange<Int>?
        var types: Set<String>? = nil
        var revision: UUID?

        func read() async throws -> [GBZGeneHit] {
            try await PangenomeAnnotations.search(source: source, tracks: tracks, query: term,
                                                  range: range, confirmed: confirmed, types: types)
        }
    }

    func intervalRequest(for track: PanGBZ.Track, range: ClosedRange<Int>, allFeatures: Bool) -> Request? {
        guard let source, reference == track.reference else { return nil }
        return Request(source: source, tracks: [track], confirmed: confirmed, term: "", range: range,
                       types: allFeatures ? [] : nil, revision: refreshID)
    }

    func laneRequest(for track: PanGBZ.Track, range: ClosedRange<Int>, isAlignment: Bool) -> Request? {
        // Changing the window height or opening the drawer must not expand
        // a wide graph query to thousands of overlapping transcripts and exons.
        intervalRequest(for: track, range: range, allFeatures: isAlignment || range.count <= 5_000)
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
    let reference: String
    @Environment(\.isEnabled) private var enabled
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
        .popover(isPresented: Binding(get: { enabled && genes.choosingSource }, set: { if enabled { genes.choosingSource = $0 } })) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Annotations · " + reference).fontWeight(.semibold)
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise") {
                        confirm = nil
                        Task { await genes.refresh(reference) }
                    }.labelStyle(.iconOnly).disabled(genes.loading)
                }
                if let error = genes.sourceError {
                    Text(error)
                } else if genes.loading {
                    ProgressView("Reading project references…")
                } else if genes.sources.isEmpty {
                    Text("Add an annotated .lungfishref bundle to this project, then refresh.")
                } else {
                    Menu(genes.source?.label ?? "Choose a matching reference") {
                        ForEach(genes.sources, id: \.self) { source in
                            let matches = PangenomeAnnotations.matches(source: source, reference: reference)
                            let unknown = PangenomeAnnotations.requiresConfirmation(source: source)
                            let unavailable = !matches && !unknown
                            let identifier = source.assembly ?? source.accession ?? "Unspecified assembly"
                            let reason = unavailable ? " · Does not match " + reference : ""
                            Button(source.label + " · " + identifier + reason) {
                                confirm = nil
                                if matches { genes.bind(source, to: reference) }
                                else { confirm = source }
                            }.disabled(unavailable)
                        }
                    }
                    if let choice = confirm {
                        Text("Only use " + choice.name + " if you have verified that its coordinates match " +
                             reference + ". No coordinate conversion is performed.")
                        HStack {
                            Button("Coordinates match") {
                                genes.bind(choice, to: reference, confirmed: true)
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
        .onChange(of: reference) { _, _ in confirm = nil }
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
    var alignment: PanPileupState? = nil

    private var heading: Font { ContentTypographyModel.shared.font(for: .emphasizedBody) }
    private var detail: Font { ContentTypographyModel.shared.font(for: .detail) }

    private var showingPaths: Bool { alignment == nil && genes.showsPaths }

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
        if let alignment {
            Button("Zoom to feature") { alignment.focus(gene) }
            Button("Deselect") { genes.clearGene() }
        } else {
            Button(showingPaths ? "Show graph" : "Flanking paths") { genes.togglePaths() }
            if !showingPaths { Button("Zoom to feature") { genes.open(gene, in: model) } }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: gene.name).font(heading).textSelection(.enabled)
            if gene.id != gene.name, !gene.id.isEmpty, gene.id != "." {
                Text(verbatim: gene.id).font(detail).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if !showingPaths, let product = value(["product", "description", "Description"]),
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
            if let full = gene.fullRange {
                LabeledContent("Full feature", value: full.lowerBound.formatted() + "–" + full.upperBound.formatted())
                    .help("The feature extends beyond this guide. Zoom shows only the portion on this guide.")
            }
            LabeledContent("Genomic span", value: (gene.fullRange ?? gene.range).count.formatted() + " bp")
            if gene.blocks.count > 1 {
                LabeledContent("Blocks", value: gene.blocks.count.formatted())
                LabeledContent("Annotated bases", value: gene.blocks.reduce(0) { $0 + $1.count }.formatted())
                    .help("Sum of the block lengths. The genomic span also includes gaps between blocks.")
            }
            if !showingPaths {
                if let biotype = value(["biotype"]) {
                    LabeledContent("Biotype", value: biotype).textSelection(.enabled)
                } else if let transcript = value(["transcript_biotype", "transcript_type"]) {
                    LabeledContent("Transcript type", value: transcript).textSelection(.enabled)
                } else if let geneType = value(["gene_biotype", "gene_type"]) {
                    LabeledContent("Gene type", value: geneType).textSelection(.enabled)
                }
            }
            if let source = genes.source {
                LabeledContent("Source", value: source.label).font(detail).foregroundStyle(.secondary)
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
                if !showingPaths {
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
    /// Following a read can change the coordinate guide while the graph remains mounted.
    var alignmentGuide: PanGBZ.Track? {
        guard readMappings.screen == .mappings, readMappings.alignments else { return nil }
        return readMappings.pileup.place?.track
    }

    var annotationTrack: PanGBZ.Track? { alignmentGuide ?? gbzState?.track }

    package var featureContext: PanFeatureContext? {
        guard let state = gbzState, let guide = annotationTrack, let source = state.genes.source,
              state.genes.reference == guide.reference else { return nil }
        return PanFeatureContext(source: source,
                                 tracks: state.archive.tracks.filter { $0.reference == guide.reference },
                                 confirmed: state.genes.confirmed, revision: state.genes.refreshID)
    }

    package var featureContig: String? { annotationTrack?.contig }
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
        guard let state = gbzState, let source = state.genes.source,
              track.reference == annotationTrack?.reference, state.genes.reference == track.reference,
              let range = source.guideRange(track, start: start, end: end) else { return }
        var hit = GBZGeneHit(name: name, id: id, track: track, range: range, strand: strand)
        let full = (start + 1)...end
        if range != full { hit.fullRange = full }
        hit.type = type
        hit.renderKey = key
        hit.trackID = trackID
        hit.qualifiers = qualifiers
        hit.blocks = blocks
        if alignmentGuide != nil {
            readMappings.pileup.focus(hit)
            state.genes.select(hit, in: state)
        } else {
            state.genes.open(hit, in: state)
        }
    }
}
