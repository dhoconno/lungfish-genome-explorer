// SPDX-License-Identifier: MIT
import AppKit
import LungfishIO
import LungfishKit
import SwiftUI

enum PanPane: Hashable { case combined, sidebar, content, inspector }

/// One selection shared by an existing LGE viewer and its Inspector.
@MainActor @Observable
package final class PangenomeWorkspace {
    let project: URL
    let readOnly: Bool
    var document: PanDocument
    package var session: PanDocument.Session
    package fileprivate(set) var saved: PanDocument.Session
    var selectedFamily: Int?
    let cohortState: PanCohortState?
    let gbzState: GBZState?
    var status: String?
    var error: String?
    weak var window: NSWindow?
    var displaySelection: (() -> Void)?
    var task: Task<Void, Never>?
    var past = [PanSelection]()
    var future = [PanSelection]()
    /// Saved read mappings for this GBZ graph and the Read Mapping screen state.
    package let readMappings = PanReadMappingState()

    func navigate(_ target: PanSelection) {
        guard let current = session.selection, target != current else { return }
        past = Array(past.suffix(99)) + [current]
        future = []
        session.selection = target
    }

    package init(_ document: PanDocument, project: URL, readOnly: Bool, window: NSWindow?,
                 savedView: PanDocument.Session? = nil,
                 warning: String? = nil, displaySelection: (() -> Void)? = nil) {
        if case .cohort(let cohort) = document.content {
            let state = PanCohortState(cohort)
            state.displaySelection = displaySelection
            cohortState = state
        } else { cohortState = nil }
        if case .gbz(let archive) = document.content {
            let bundle = GBZAnnotationBundle(url: document.location.deletingLastPathComponent(), digest: document.digest)
            let state = GBZState(archive, project: project, bundle: bundle)
            state.displaySelection = displaySelection
            gbzState = state
        } else { gbzState = nil }
        self.document = document
        self.project = project
        self.readOnly = readOnly
        self.session = document.session
        self.saved = savedView ?? document.session
        self.window = window
        self.error = warning
        self.displaySelection = displaySelection
    }

    package var isMatrix: Bool { if case .matrix = document.content { return true }; return false }
    package var sourceName: String { document.sourceName }
    package var bundleURL: URL { document.location.deletingLastPathComponent() }
    package var digest: String { document.digest }
    package func deactivate() {
        task?.cancel()
        task = nil
        readMappings.cancel()
        displaySelection = nil
    }

    /// Lists saved mappings for this graph again. The app calls this when a run finishes.
    package func reloadMappings() {
        guard gbzState != nil else { return }
        readMappings.reload(project: project, digest: digest)
    }

    package var viewer: some View { PanWorkspace(model: self) }
    package var inspector: some View { PanDataPane(model: self, pane: .inspector) }
    package var metadata: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(isMatrix ? "Gene families" : cohortState == nil ? "Sequence graph" : "Cohort variants").font(ContentTypographyModel.shared.font(for: .emphasizedBody))
                entry("Source", document.sourceName)
                entry("Size", ByteCountFormatter.string(fromByteCount: Int64(document.sourceSize), countStyle: .file))
                switch document.content {
                case .gbz(let archive):
                    entry("Nodes", archive.graph.nodeCount.formatted())
                    entry("Path fragments", archive.graph.paths.count.formatted())
                    entry("Sample labels", archive.graph.samples.count.formatted())
                    entry("Reference tracks", archive.tracks.count.formatted())
                    Text("GBZ retains the complete graph. The viewer decodes a local region at a time. Sample labels can include references.")
                case .cohort(let vcf):
                    entry("Sites", vcf.count.formatted())
                    entry("Samples", vcf.samples.count.formatted())
                    entry("Contigs", vcf.contigs.count.formatted())
                    Text("Multisample VCF. Coordinates refer to the source assembly. The index checks positions on import and validates sample fields when you visit a site.")
                case .graph(let g):
                    entry("Segments", g.segments.count.formatted())
                    entry("Links", (g.links.count - g.jumpCount).formatted())
                    entry("Jumps", g.jumpCount.formatted())
                    entry("Records", g.paths.count.formatted())
                    if !g.headerTags.isEmpty { entry("Header", g.headerTags.prefix(12).joined(separator: "  ")) }
                    Text("Visits follow the recorded step order. Graph spacing does not measure distance. A nonmatch does not establish absence.")
                case .matrix(let table):
                    entry("Families", table.families.count.formatted())
                    entry("Samples", table.samples.count.formatted())
                    Text("Missing calls are excluded. Presence does not establish copy number or orthology.")
                }
                Divider()
                Text("Source SHA-256").font(ContentTypographyModel.shared.font(for: .emphasizedBody))
                Text(verbatim: document.digest).font(.caption.monospaced()).textSelection(.enabled)
            }.padding().frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func entry(_ title: String, _ value: String) -> some View {
        InspectorKeyValueRow(title, value: value, font: ContentTypographyModel.shared.font(for: .body))
    }
}

private struct PanDataPane: View {
    @Bindable var model: PangenomeWorkspace
    let pane: PanPane
    var body: some View {
        Group {
            switch model.document.content {
            case .gbz:
                PanGBZPane(model: model, pane: pane)
            case .cohort:
                PanCohortView(model: model.cohortState, pane: pane)
            case .graph(let graph):
                PangenomeGraphView(graph: graph, selection: Binding(get: {
                    model.session.selection ?? graph.initialSelection
                }, set: { new in
                    model.navigate(new)
                    model.displaySelection?()
                }), pane: pane)
                .id(model.session.delimiter)
            case .matrix(let table):
                FamilyMatrixView(table: table, session: $model.session, pane: pane, selectedFamily: $model.selectedFamily)
                    .onChange(of: model.selectedFamily) { if pane == .content { model.displaySelection?() } }
            }
        }
        .disabled(model.status != nil)
    }
}

/// Keeps the graph viewer mounted while the Read Mapping screen covers it, so
/// its position, selection and loaded region survive the switch.
private struct PanGBZPane: View {
    @Bindable var model: PangenomeWorkspace
    let pane: PanPane
    private var mapping: Bool { model.readMappings.screen == .mappings }

    var body: some View {
        switch pane {
        case .content:
            ZStack {
                graph(.content)
                if mapping { PanReadMappingView(model: model) }
            }
        case .inspector:
            if mapping { PanReadMappingInspector(model: model) } else { GBZView(model: model.gbzState, pane: .inspector) }
        case .combined:
            HStack(spacing: 0) {
                ZStack {
                    graph(.content)
                    if mapping { PanReadMappingView(model: model) }
                }
                Divider()
                Group {
                    if mapping { PanReadMappingInspector(model: model) } else { GBZView(model: model.gbzState, pane: .inspector) }
                }.frame(width: 285)
            }
        case .sidebar:
            EmptyView()
        }
    }

    private func graph(_ pane: PanPane) -> some View {
        GBZView(model: model.gbzState, pane: pane)
            .opacity(mapping ? 0 : 1)
            .allowsHitTesting(!mapping)
            .accessibilityHidden(mapping)
            .disabled(mapping)
    }
}

private struct PanWorkspace: View {
    @Bindable var model: PangenomeWorkspace
    @State private var mapping = false
    @State private var separator = "#"
    private var session: PanDocument.Session {
        get { model.session }
        nonmutating set { model.session = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            controls(model.document)
            Divider()
            PanDataPane(model: model, pane: .content)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { model.reloadMappings() }
        .task(id: model.annotationTrack?.reference) {
            if let reference = model.annotationTrack?.reference {
                await model.gbzState?.genes.discover(reference)
            }
        }
        .overlay {
            if let status = model.status {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(status)
                    Button("Cancel") { model.task?.cancel() }
                }.padding().background(.regularMaterial)
            }
        }
        .alert("Pangenome", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: { Text(verbatim: model.error ?? "") }
    }

    private func controls(_ doc: PanDocument) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: doc.sourceName).lineLimit(1).truncationMode(.middle).font(.headline)
            Spacer(minLength: 0)
            if case .graph(let graph) = doc.content { navigation(graph) }
            if model.gbzState != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        screenPicker.pickerStyle(.segmented)
                        Label("Indexed GBZ", systemImage: "point.3.connected.trianglepath.dotted")
                            .foregroundStyle(.secondary).help("Explore a region of the project graph.")
                    }
                    screenPicker.pickerStyle(.menu)
                }
            } else if model.cohortState != nil {
                Label("Indexed VCF", systemImage: "list.bullet.rectangle").foregroundStyle(.secondary)
                    .help("Browse variant records by their position on the source assembly.")
            } else {
                if model.readOnly {
                    Text("Read only").foregroundStyle(.secondary)
                } else {
                    Button("Save View") { remember() }
                        .disabled(session == model.saved)
                        .help("Keep the current view when you close this project window. Bookmarks save the view automatically.")
                }
                Menu("Export") {
                    if case .graph(let graph) = doc.content, let s = session.selection {
                        Button("Oriented Segment FASTA…") { save(doc, .segment) }.disabled(graph.segment(s.segmentID)?.sequence == nil)
                        Button("Followed Path FASTA…") { save(doc, .path) }
                            .disabled(s.pathIndex.map { graph.paths[$0].issue != nil } ?? true)
                        Button("Matching Paths in This Direction FASTA…") { save(doc, .matching) }.disabled(graph.paths.isEmpty)
                        Button("Matching Visits in This Direction TSV…") { save(doc, .visits) }.disabled(graph.paths.isEmpty)
                        Button("Local Graph SVG…") { save(doc, .graph) }
                    } else {
                        Button("Filtered Matrix Rtab…") { save(doc, .matrix) }
                    }
                    Divider()
                    Button("Original File…") { save(doc, .original) }
                }.fixedSize()
            }
        }
        .controlSize(.small).padding(.horizontal, 12).frame(height: 36)
        .disabled(model.status != nil)
    }

    private var screenPicker: some View {
        Picker("Show", selection: Binding(get: { model.readMappings.screen }, set: { next in
            if next == .graph, model.readMappings.alignments, let graph = model.gbzState {
                model.readMappings.pileup.showInGraph(graph)
            }
            model.readMappings.screen = next
        })) {
            Text("Graph").tag(PanReadMappingState.Screen.graph)
            Text("Read Mapping").tag(PanReadMappingState.Screen.mappings)
        }
        .labelsHidden().fixedSize()
        .help("Switch between the graph and the read mappings saved for it.")
    }

    @ViewBuilder private func navigation(_ graph: GFAGraph) -> some View {
        if let current = session.selection {
            ControlGroup {
                Button("Back", systemImage: "chevron.left") {
                    if let target = model.past.popLast() { model.future.append(current); session.selection = target }
                }.disabled(model.past.isEmpty).keyboardShortcut("[", modifiers: .command)
                Button("Forward", systemImage: "chevron.right") {
                    if let target = model.future.popLast() { model.past.append(current); session.selection = target }
                }.disabled(model.future.isEmpty).keyboardShortcut("]", modifiers: .command)
            }.labelStyle(.iconOnly).fixedSize()
            Menu {
                Button(session.bookmarks.contains(current) ? "Remove Bookmark" : "Bookmark Selection") {
                    if session.bookmarks.contains(current) { session.bookmarks.removeAll { $0 == current } }
                    else { session.bookmarks.append(current) }
                    remember()
                }.disabled(model.readOnly)
                Divider()
                ForEach(session.bookmarks, id: \.self) { item in
                    Button(bookmarkLabel(item, graph)) { model.navigate(item) }
                }
            } label: {
                Image(systemName: session.bookmarks.contains(current) ? "bookmark.fill" : "bookmark")
            }.fixedSize().accessibilityLabel("Bookmarks")
            if !graph.paths.isEmpty {
                Button(session.delimiter == nil ? "Map Samples…" : "PanSN \(session.delimiter ?? "")") {
                    separator = session.delimiter ?? "#"
                    mapping.toggle()
                }.popover(isPresented: $mapping) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Interpret P names as PanSN").font(.headline)
                        Text("Confirm sample, haplotype and contig fields. W records keep their own metadata.")
                        TextField("Separator", text: $separator)
                        Text(verbatim: "Example   sample\(separator)1\(separator)contig")
                        HStack {
                            Button("Clear Mapping") { remap(nil) }.disabled(session.delimiter == nil)
                            Spacer()
                            Button("Apply") { remap(separator) }.disabled(separator.utf8.count != 1)
                        }
                    }.frame(width: 285).padding()
                }
            }
        }
    }

    private func bookmarkLabel(_ item: PanSelection, _ graph: GFAGraph) -> String {
        let path = item.pathIndex.map { graph.paths[$0].id } ?? "Segment"
        let step = item.stepIndex.map { " · step \($0 + 1)" } ?? ""
        return path + step + " · " + graph.focus(item).label + (item.branch.map { " → " + $0.label } ?? "")
    }

    private func remember() {
        guard !model.readOnly else { return }
        let doc = model.document, state = session, project = model.project
        run("Saving view…") {
            try await Self.background { try doc.remember(state, in: project) }
            model.saved = state
        }
    }

    private func remap(_ delimiter: String?) {
        mapping = false
        let doc = model.document
        var state = session
        state.delimiter = delimiter
        run("Updating samples…") { [state] in
            let updated = try await Self.background { try doc.remap(state) }
            model.document = updated
            session = updated.session
        }
    }

    private func run(_ label: String, action: @escaping @MainActor () async throws -> Void) {
        guard model.status == nil else { return }
        model.status = label
        model.task = Task {
            defer { model.task = nil; model.status = nil }
            do { try await action() }
            catch { if !Task.isCancelled { model.error = error.localizedDescription } }
        }
    }

    @concurrent private static func background<T: Sendable>(_ action: @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        return try action()
    }

    private func save(_ doc: PanDocument, _ format: PanExport) {
        guard let window = model.window, window.attachedSheet == nil else { return }
        let state = session
        let panel = NSSavePanel()
        panel.nameFieldStringValue = format.filename(doc)
        panel.directoryURL = model.project
        panel.message = "The accompanying .lungfish-provenance.json records the input and settings."
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return }
            let bundle = doc.location.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            guard !url.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with: bundle.pathComponents) else {
                model.error = "Choose a location outside the source bundle."
                return
            }
            run("Exporting…") { try await Self.background { try format.write(doc, state, to: url) } }
        }
    }
}
