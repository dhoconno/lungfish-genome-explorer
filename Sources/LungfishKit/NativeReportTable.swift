import AppKit
import SwiftUI
import LungfishIO
import LungfishWorkflow

/// Only explicit button actions navigate. Highlight changes from the
/// mapping are one-way observations and never issue a new viewer command.
@MainActor @Observable
package final class ReportIntervalLink {
    package private(set) var position: AlignmentCoordinateSelection?
    private let active: () -> Bool
    package let navigate: (AlignmentCoordinateSelection) -> Bool

    package func receive(_ selection: AlignmentCoordinateSelection?) {
        position = active() ? selection : nil
    }

    package init(position: AlignmentCoordinateSelection?, active: @escaping () -> Bool, navigate: @escaping (AlignmentCoordinateSelection) -> Bool) {
        self.active = active
        self.position = position
        self.navigate = navigate
    }
}

package struct NativeReportTable: View {
    let link: ReportIntervalLink?
    let archiveSamples: Bool
    @State private var highlighted: Int?
    let url: URL
    let table: ReportTable
    let digest: String
    let memory: ReportTableMemory
    @Binding var exported: URL?
    @AppStorage("LGE.reportLayouts.v1") private var stored = Data()
    @State private var layout = ReportPreset.original
    @State private var query = ""
    @State private var filters = ReportTable.Filters()
    @State private var filtering = false
    @State private var order = [ReportTable.Sort]()
    @State private var selection = Set<Int>()
    @State private var ids = [Int]()
    @State private var displayed: Filter?
    @State private var errorMessage: String?
    @State private var format = "xlsx"
    @State private var editing = false
    @State private var saving = false
    @State private var copying = false

    @State private var notice: String?

    package init(url: URL, table: ReportTable, digest: String, memory: ReportTableMemory, exported: Binding<URL?>,
                 link: ReportIntervalLink? = nil, archiveSamples: Bool = false) {
        self.archiveSamples = archiveSamples
        self.link = link
        self.url = url
        self.table = table
        self.digest = digest
        self.memory = memory
        _exported = exported
        let saved = memory.restore(table: table, digest: digest)
        _layout = State(initialValue: saved.layout)
        _order = State(initialValue: saved.order)
        _query = State(initialValue: saved.query)
        _filters = State(initialValue: saved.filters)
        _notice = State(initialValue: saved.notice)
    }

    private struct Filter: Equatable, Sendable {
        let query: String
        let filters: ReportTable.Filters
        let order: [ReportTable.Sort]
    }

    private var filter: Filter { Filter(query: query, filters: filters, order: order) }
    private var copies: [ReportPreset] { (try? JSONDecoder().decode([ReportPreset].self, from: stored)) ?? [] }
    private var layouts: [ReportPreset] { [.original, .ryan] + copies }
    private var columns: [ReportPreset.Column] { (try? layout.resolved(for: table)) ?? [] }

    package var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Menu(layout.name) {
                    ForEach(layouts) { item in
                        Button(item.name) {
                            do {
                                _ = try item.resolved(for: table)
                                layout = item
                                errorMessage = nil
                            } catch { errorMessage = error.localizedDescription }
                        }
                    }
                }.fixedSize()
                Button("Customize…") { editing = true }
                    .sheet(isPresented: $editing) {
                        ReportLayoutEditor(columns: columns) { updated in
                            do {
                                var copy = layout.duplicate(named: updated.name)
                                copy.columns = updated.columns
                                _ = try copy.resolved(for: table)
                                let existing = stored.isEmpty ? [] : try JSONDecoder().decode([ReportPreset].self, from: stored)
                                stored = try JSONEncoder().encode(existing + [copy])
                                layout = copy
                                errorMessage = nil
                            } catch { errorMessage = error.localizedDescription }
                        }
                    }
                Menu("View") {
                    Button("Select All Shown") { selection = Set(ids) }.disabled(ids.isEmpty || displayed != filter)
                    Button("Clear Selection") { selection = [] }.disabled(selection.isEmpty)
                    Divider()
                    Button("Save View for This File") {
                        memory.save(layout: layout, query: query, order: order, digest: digest, filters: filters)
                        notice = "Layout, search, filters and sort saved on this Mac."
                    }.disabled(!memory.canSave)
                    Button("Prefer This Layout for This Project") {
                        memory.prefer(layout)
                        notice = "Compatible project tables will use this layout on this Mac."
                    }.disabled(!memory.canPrefer)
                    Button("Restore Original Project Default") {
                        memory.prefer(.original)
                        notice = "Project default restored to Original."
                    }.disabled(!memory.canPrefer)
                }.fixedSize()
                Button(filters.rules.isEmpty ? "Filter…" : "Filters (\(filters.rules.count))…") { filtering = true }
                    .sheet(isPresented: $filtering) {
                        ReportFilterEditor(headers: table.headers, columns: columns, filters: filters) {
                            filters = $0
                            notice = nil
                            errorMessage = nil
                        }
                    }
                TextField("Find all words", text: $query)
                Button("Reset") {
                    memory.reset()
                    notice = nil
                    query = ""
                    filters = .init()
                    order = []
                    selection = []
                    layout = .original
                    errorMessage = nil
                }
            }
            if let notice { Text(notice).foregroundStyle(.secondary) }
            if let errorMessage { Text(errorMessage).foregroundStyle(Color.lungfishDangerFallback).textSelection(.enabled) }
            if link != nil { navigationBar }
            ScrollViewReader { reader in
                grid.onChange(of: highlighted) { _, row in
                    if let row { reader.scrollTo(row, anchor: .center) }
                }
            }
            HStack {
                Text("\(ids.count) of \(table.rows.count) rows · \(selection.count) selected")
                Spacer()
                Button(copying ? "Copying…" : "Copy Selected") { copyRows() }
                    .disabled(copying || selection.isEmpty || displayed != filter)
                Picker("Format", selection: $format) {
                    ForEach(["xlsx", "tsv", "csv"], id: \.self) { Text($0.uppercased()).tag($0) }
                }.labelsHidden().fixedSize()
                Button(selection.isEmpty ? "Export Shown…" : "Export Selected…") { export() }
                    .disabled(saving || displayed != filter)
            }
        }
        .onChange(of: link?.position) { _, position in
            highlight(position)
        }
        .task(id: filter) {
            let request = filter
            do {
                if let displayed, displayed.query != request.query {
                    try await Task.sleep(for: .milliseconds(150))
                }
                let result = try await Self.match(table, request)
                try Task.checkCancellation()
                ids = result
                selection.formIntersection(result)
                displayed = request
                if let link { highlight(link.position) }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
                ids = []
                selection = []
                displayed = nil
            }
        }
    }

    @concurrent private static func match(_ table: ReportTable, _ filter: Filter) async throws -> [Int] {
        try table.rowIDs(query: filter.query, order: filter.order, filters: filter.filters)
    }

    private func highlight(_ position: AlignmentCoordinateSelection?) {
        guard let position else { highlighted = nil; return }
        if let highlighted, ids.contains(highlighted), table.coveragePosition(row: highlighted) == position { return }
        highlighted = table.overlappingRow(position, visible: ids)
    }

    private func jump(_ row: Int) {
        guard let position = table.coveragePosition(row: row), link?.navigate(position) == true else {
            errorMessage = "Reopen the original mapping and make the source track visible before navigating."
            return
        }
        errorMessage = nil
        highlighted = row
    }

    private var navigationBar: some View {
        let index = highlighted.flatMap { ids.firstIndex(of: $0) }
        return HStack {
            Button("Previous") {
                if let index, index > 0 { jump(ids[index - 1]) }
            }.disabled((index ?? 0) <= 0)
            Button("Next") {
                let next = (index ?? -1) + 1
                if ids.indices.contains(next) { jump(ids[next]) }
            }.disabled((index ?? -1) + 1 >= ids.count)
            if let highlighted, let position = table.coveragePosition(row: highlighted) {
                let coordinates = "\(position.contig):\(position.start + 1)-\(position.end)"
                Text(coordinates).monospacedDigit().textSelection(.enabled)
                Button("Copy Coordinates") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(coordinates, forType: .string)
                }
            }
        }
    }

    private var grid: some View {
        let fields = columns
        let indexes = fields.compactMap { field in table.headers.firstIndex(of: field.field) }
        return ReportGridViewport {
            HStack(spacing: 6) {
                if link != nil { Color.clear.frame(width: 62, height: 16) }
                Color.clear.frame(width: 16, height: 16)
                ForEach(fields, id: \.field) { field in
                    let rank = order.firstIndex { $0.column == field.field }
                    let suffix = rank.map { " \($0 + 1)" + (order[$0].ascending ? "↑" : "↓") } ?? ""
                    Button(field.title + suffix) {
                        if let rank {
                            if order[rank].ascending { order[rank] = .init(column: field.field, ascending: false) }
                            else { order.remove(at: rank) }
                        } else { order.append(.init(column: field.field, ascending: true)) }
                    }.frame(width: width(field), alignment: .leading)
                        .help("Add a sort key. Click again for descending, then remove.")
                }
            }.padding(.vertical, 4).background(.background)
        } rows: {
            ForEach(ids, id: \.self) { row in
                HStack(spacing: 6) {
                    if link != nil {
                        Button("Zoom") { jump(row) }.frame(width: 62)
                            .accessibilityLabel("Zoom to interval in row \(row + 1)")
                    }
                    Toggle("Row \(row + 1)", isOn: Binding(get: { selection.contains(row) }, set: { on in
                        if on { selection.insert(row) } else { selection.remove(row) }
                    })).labelsHidden().toggleStyle(.checkbox)
                    ForEach(fields.indices, id: \.self) { col in
                        let value = table.rows[row][indexes[col]]
                        Text(verbatim: value).lineLimit(1).frame(width: width(fields[col]), alignment: .leading)
                            .help(value).textSelection(.enabled)
                    }
                }
                .id(row)
                .background(highlighted == row ? Color.accentColor.opacity(0.18) : Color.clear)
                Divider()
            }
        }
    }

    private func width(_ column: ReportPreset.Column) -> CGFloat {
        CGFloat(max(85, (column.width ?? 16) * 8))
    }

    private func copyRows() {
        let indices = columns.compactMap { column in table.headers.firstIndex(of: column.field) }
        copying = true
        let change = NSPasteboard.general.changeCount
        Task { [table, ids, selection] in
            defer { copying = false }
            let text = await Self.clipboard(table, ids: ids, selection: selection, indices: indices)
            guard NSPasteboard.general.changeCount == change else {
                notice = "The clipboard changed while preparing these rows. Copy again to replace it."
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }

    @concurrent private static func clipboard(
        _ table: ReportTable, ids: [Int], selection: Set<Int>, indices: [Int]
    ) async -> String {
        var text = ""
        var first = true
        for row in ids where selection.contains(row) {
            if !first { text.append("\n") }
            text += ScientificTableWriter.clipboardRow(indices.map { table.rows[row][$0] })
            first = false
        }
        return text
    }

    private func export() {
        let panel = NSSavePanel()
        panel.treatsFilePackagesAsDirectories = true
        panel.directoryURL = ProjectTempDirectory.findProjectRoot(url)
        panel.title = "Choose a new folder for the report and its provenance"
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + " report"
        guard panel.runModal() == .OK, let output = panel.url else { return }
        var args = [archiveSamples ? "--project" : "--input", url.path, "--output", output.path, "--preset", layout.id,
                    "--source-digest", digest, "--file-type", format, "--format", "json"]
        if archiveSamples { args.append("--archive-samples") }
        if !query.isEmpty { args += ["--query", query] }
        if !selection.isEmpty { args += ["--rows", ReportTable.rowArgument(selection)] }
        do {
            if !filters.rules.isEmpty {
                args += ["--filters-json", String(decoding: try JSONEncoder().encode(filters), as: UTF8.self)]
            }
            if !order.isEmpty { args += ["--order-json", String(decoding: try JSONEncoder().encode(order), as: UTF8.self)] }
            if UUID(uuidString: layout.id) != nil {
                args += ["--layout-json", String(decoding: try JSONEncoder().encode(layout), as: UTF8.self)]
            }
        } catch { errorMessage = error.localizedDescription; return }
        saving = true
        errorMessage = nil
        let arguments = args
        Task {
            defer { saving = false }
            do {
                exported = try await ReportExportRunner.run(
                    arguments: arguments, title: layout.name, source: url, output: output, locks: [url]
                )
            } catch is CancellationError {} catch { errorMessage = error.localizedDescription }
        }
    }
}

struct ReportGridViewport<Header: View, Rows: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let rows: Rows

    var body: some View {
        // A pinned section in a two-axis scroll view centers short tables and
        // can draw its header over the rows when a preset changes their width.
        // Share horizontal motion, but give only the rows a vertical viewport.
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 2) {
                header.fixedSize(horizontal: true, vertical: true)
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        rows
                    }
                }
                .defaultScrollAnchor(.topLeading, for: .alignment)
            }
        }
        .defaultScrollAnchor(.topLeading, for: .alignment)
    }
}
