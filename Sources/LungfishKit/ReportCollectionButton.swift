import AppKit
import SwiftUI
import LungfishIO
import LungfishWorkflow

package struct ReportCollectionButton<Preview: View>: View {
    let source: URL
    let preview: (URL) -> Preview
    @State private var presenting = false

    package init(source: URL, @ViewBuilder preview: @escaping (URL) -> Preview) {
        self.source = source
        self.preview = preview
    }

    package var body: some View {
        Button("Report Collection…") { presenting = true }
            .sheet(isPresented: $presenting) {
                CollectionEditor(source: source, preview: preview)
            }
    }
}

private struct CollectionEditor<Preview: View>: View {
    let source: URL
    let preview: (URL) -> Preview
    @Environment(\.dismiss) private var dismiss
    @AppStorage("LGE.reportSelections.v1") private var templates = Data()
    @AppStorage("LGE.reportLayouts.v1") private var layouts = Data()
    @State private var selection = ReportCollection(name: "Report", items: [])
    @State private var root: URL?
    @State private var error: String?
    @State private var saved: [URL] = []
    @State private var showing: Artifact?
    @State private var working = false

    private struct Artifact: Identifiable {
        let id: URL
    }

    private var copies: [ReportCollection] {
        (try? JSONDecoder().decode([ReportCollection].self, from: templates)) ?? []
    }

    private var presets: [ReportPreset] {
        [.original, .ryan] + ((try? JSONDecoder().decode([ReportPreset].self, from: layouts)) ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Report collection").font(.headline)
                Spacer()
                Button("Open Saved Collection…") { open() }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField("Report name", text: $selection.name)
                Menu("Saved Selections") {
                    ForEach(copies) { template in
                        Button(template.name) {
                            selection = template.unbound()
                            saved = []
                            error = nil
                        }
                    }
                }.disabled(copies.isEmpty)
                Button("Save Selection") { saveTemplate() }.disabled(selection.items.isEmpty)
            }
            if let root {
                Text("Choose files under \(root.lastPathComponent). Saved selections keep layouts and names. Choose each sample’s files when reusing one.")
                    .foregroundStyle(.secondary)
            }
            List {
                ForEach($selection.items) { $item in
                    HStack {
                        Button(item.source.isEmpty ? "Choose File…" : (item.source as NSString).lastPathComponent) {
                            choose(replacing: item.id)
                        }.frame(width: 172, alignment: .leading).lineLimit(1).help(item.source)
                        TextField("Output name", text: $item.name)
                        Picker("Output", selection: $item.format) {
                            Text("Unchanged").tag("original")
                            if item.source.isEmpty || isTable(item.source) {
                                ForEach(["xlsx", "tsv", "csv"], id: \.self) { Text($0.uppercased()).tag($0) }
                            }
                        }.labelsHidden().frame(width: 112)
                        .onChange(of: item.format) { _, format in
                            if format == "original" { item.layout = .original }
                        }
                        Menu(item.layout.name) {
                            ForEach(presets) { layout in
                                Button(layout.name) { item.layout = layout }
                            }
                        }.disabled(item.format == "original").frame(width: 154)
                        Button {
                            let key = item.id
                            selection.items.removeAll { $0.id == key }
                        } label: {
                            Image(systemName: "minus.circle").foregroundStyle(Color.lungfishDangerFallback)
                        }
                        .accessibilityLabel("Remove \(item.name) from collection")
                    }
                }
            }.frame(minHeight: 160)
            if let error { Text(error).foregroundStyle(Color.lungfishDangerFallback).textSelection(.enabled) }
            if !saved.isEmpty {
                Text("Saved files").font(.headline)
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(saved, id: \.self) { file in
                            Button(file.lastPathComponent) { showing = Artifact(id: file) }.buttonStyle(.link)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 90)
            }
            HStack {
                Button("Add Files…") { choose(replacing: nil) }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Export Collection…") { export() }
                    .disabled(selection.items.isEmpty || selection.items.contains { $0.source.isEmpty })
            }
        }
        .disabled(working).padding(18).frame(width: 800, height: 490)
        .sheet(item: $showing) { artifact in preview(artifact.id) }
        .task {
            let base = ProjectTempDirectory.findProjectRoot(source) ?? source.deletingLastPathComponent()
            root = base.resolvingSymlinksInPath()
            if source.lastPathComponent == "collection.json" {
                await reopen(source.deletingLastPathComponent())
            } else if selection.items.isEmpty, ReportCollection.extensions.contains(source.pathExtension.lowercased()) {
                assign([source], replacing: nil)
            }
        }
    }

    private func isTable(_ path: String) -> Bool {
        ["tsv", "csv"].contains((path as NSString).pathExtension.lowercased())
    }

    private func choose(replacing id: UUID?) {
        let panel = NSOpenPanel()
        panel.directoryURL = source.deletingLastPathComponent()
        panel.treatsFilePackagesAsDirectories = true
        panel.allowsMultipleSelection = id == nil
        guard panel.runModal() == .OK else { return }
        assign(panel.urls, replacing: id)
    }

    private func assign(_ urls: [URL], replacing id: UUID?) {
        guard let root else { return }
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var result = selection.items
        for file in urls {
            let url = file.resolvingSymlinksInPath()
            guard url.path.hasPrefix(prefix), ReportCollection.extensions.contains(url.pathExtension.lowercased()) else {
                error = "Choose a supported table, workbook, document, BED or consensus file in \(root.lastPathComponent)."
                return
            }
            let path = String(url.path.dropFirst(prefix.count))
            if let id, let i = result.firstIndex(where: { $0.id == id }) {
                guard result[i].format == "original" || isTable(path) else {
                    error = "This slot expects a CSV or TSV table."
                    return
                }
                result[i].source = path
            } else {
                result.append(.init(source: path, name: url.deletingPathExtension().lastPathComponent,
                                    format: "original", layout: .original))
            }
        }
        selection.items = result
        error = nil
    }

    private func saveTemplate() {
        do {
            let prior = templates.isEmpty ? [] : try JSONDecoder().decode([ReportCollection].self, from: templates)
            let name = selection.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !prior.contains(where: { $0.name == name }) else {
                error = "Choose a new name for this selection."
                return
            }
            let template = ReportCollection(name: name, items: selection.items)
            templates = try JSONEncoder().encode(prior + [template.unbound()])
            selection = template
            error = nil
        } catch let issue { error = issue.localizedDescription }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.directoryURL = root
        panel.treatsFilePackagesAsDirectories = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        Task { await reopen(folder) }
    }

    @concurrent private static func read(_ folder: URL) async throws -> ReportCollection.Manifest {
        try ReportCollection.open(in: folder)
    }

    private func reopen(_ folder: URL) async {
        working = true
        defer { working = false }
        saved = []
        do {
            let manifest = try await Self.read(folder)
            saved = manifest.files.map { folder.appendingPathComponent($0.fileName) }
            selection = manifest.collection.unbound()
            error = nil
        } catch let issue { error = issue.localizedDescription }
    }

    private func export() {
        guard let root else { return }
        let panel = NSSavePanel()
        panel.title = "Choose a new report folder"
        panel.directoryURL = root
        panel.treatsFilePackagesAsDirectories = true
        panel.nameFieldStringValue = selection.name
        guard panel.runModal() == .OK, let output = panel.url else { return }
        let captured = selection
        working = true
        Task {
            defer { working = false }
            do {
                let args = ["--input", root.path, "--output", output.path, "--collection-json", try captured.json(), "--format", "json"]
                let manifest = try await ReportExportRunner.run(
                    arguments: args, title: captured.name, source: source, output: output,
                    locks: captured.items.map { root.appendingPathComponent($0.source) }
                )
                await reopen(manifest.deletingLastPathComponent())
            } catch is CancellationError {} catch let issue { error = issue.localizedDescription }
        }
    }
}
